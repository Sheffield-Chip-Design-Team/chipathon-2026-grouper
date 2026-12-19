"""EM check of a power grid exported by em_psm_entry.tcl (write_pg_spice).

Solves each net's resistor network (sources and loads as PDNSim set them) for
signed branch currents, scales them by --scale (em_psm_run.sh: 1.25 for
placement-estimated parasitics; routed max-RC SPEF of the same design reads
x1.20), then checks, against
the techlef DC limits (DCCURRENTDENSITY, the foundry's 125 C values):
  * every PDN cross-section: same-net shapes on a layer that touch or overlap
    are merged into one piece of metal; for each band between shape edges the
    metal's cross-section splits into separate intervals, and each interval's
    net current (the signed sum of every branch crossing it) is held against
    J x the interval's width. So overlapping shapes share one width, and the
    parallel PDNSim branches of a wide shape are summed;
  * every via branch: PDNSim lumps the cuts between two nodes into one
    resistor of R = RESISTANCE(cut) / cuts, so the branch's cut count is
    RESISTANCE / R, checked at DCCURRENTDENSITY (mA per cut);
  * every supply finger: the current the sources in its span deliver, against
    J(Metal2) x the finger's height, as the parent's finger carries it. With
    --pad the sources are replaced by the IO pad cell's own metal (see
    pad_attach), solved fed from its bond only and from bond plus ring rails.
PDNSim leaves gaps in some shapes' chains of nodes (a resistor missing
between two consecutive centre-line nodes of one continuous strap); patch()
joins those with the shape's own rho x L / W, only where no path inside the
shape already joins them. Without the patch the check reads high (current is
forced round the gap); the PDNSim cross-check below uses the unpatched model.
Wire branches outside every grid shape must lie inside a placed instance (the
cell's or macro's own pin metal, covered by its library) and are reported
with their largest current; any other branch over 0.01 mA fails the check, as
does a source outside every finger. Also compares the solved currents with
PDNSim's own EM report as a consistency check.

    python3 em_psm_check.py OUTDIR [--limit 1.0] [--scale 1.0] [--top 15] [--box x1,y1,x2,y2]
                           [--pad NET=pad.csv ...] [--pad-mode bond,ring]
Exit status 1 if anything exceeds --limit or is unchecked.
"""
import collections
import csv
import os
import re
import sys

import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spla
import scipy.sparse.csgraph  # noqa: F401  (sp.csgraph)

D = sys.argv[1]
LIMIT, TOP, BOX, SCALE = 1.0, 15, None, 1.0
for i, a in enumerate(sys.argv):
    if a == "--limit": LIMIT = float(sys.argv[i + 1])
    if a == "--top": TOP = int(sys.argv[i + 1])
    if a == "--box": BOX = [float(v) for v in sys.argv[i + 1].split(",")]
    if a == "--scale": SCALE = float(sys.argv[i + 1])
PADS, PAD_MODES = {}, ["bond", "ring"]
for i, a in enumerate(sys.argv):
    if a == "--pad":
        net_, path_ = sys.argv[i + 1].split("=", 1); PADS[net_] = path_
    if a == "--pad-mode": PAD_MODES = sys.argv[i + 1].split(",")
if not PADS: PAD_MODES = [None]
DBU = 2000.0
PDK = os.environ.get("PDK_ROOT", os.path.join(os.path.dirname(__file__), "../../../../../../gf180mcu"))
TLEF = f"{PDK}/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/techlef/gf180mcu_fd_sc_mcu7t5v0__nom.tlef"
J = {}
for m in re.finditer(r"^LAYER (\w+)\s*$(.*?)^END \1", open(TLEF).read(), re.S | re.M):
    d = re.search(r"DCCURRENTDENSITY AVERAGE ([\d.]+)", m.group(2))
    if d: J[m.group(1)] = float(d.group(1))
LIMCUT = {k: v for k, v in J.items() if k.startswith("Via")}   # mA per cut (GF180 DRM table)
RCUT = {}
for m in re.finditer(r"^LAYER (Via\d)\s*$(.*?)^END \1", open(TLEF).read(), re.S | re.M):
    r_ = re.search(r"RESISTANCE ([\d.]+)", m.group(2))
    if r_: RCUT[m.group(1)] = float(r_.group(1))
CUT = {("Metal1", "Metal2"): "Via1", ("Metal2", "Metal3"): "Via2", ("Metal3", "Metal4"): "Via3",
       ("Metal4", "Metal5"): "Via4"}
NODE = re.compile(r"^(?:Node|ITermNode|BPinNode)?_?(Metal\d)_(-?\d+)_(-?\d+)$")


def solve(path, net=None, pad_mode=None):
    """Return [(n1, n2, signed mA n1->n2, ohm)], total load mA, total source mA.
    With net, first patch PDNSim's model where it leaves a gap in a grid
    shape's centre-line chain of nodes (seen 18 Dec 2026: a Metal5 column with
    no resistor between two consecutive centre nodes, 9 um apart, which forced
    its current into the ring below): consecutive centre-line nodes of a shape
    that are not linked directly or through one node are joined with the
    shape's own resistance, rho x length / width."""
    idx, R, V, I = {}, [], {}, collections.Counter()

    def ix(n):
        if n not in idx: idx[n] = len(idx)
        return idx[n]
    for line in open(path):
        t = line.split()
        if not t or t[0].startswith("*"): continue
        if t[0][0] == "R":
            R.append((ix(t[1]), ix(t[2]), float(t[3].split("=")[1])))
        elif t[0][0] == "V":
            V[ix(t[1])] = float(t[4])
        elif t[0][0] == "I":
            I[ix(t[1])] += float(t[4])          # drawn from the node to ground
    if net: R += patch(idx, R, net)
    couple = []
    if pad_mode and net in PADS:
        couple = pad_attach(idx, R, V, net, pad_mode)
    n = len(idx)
    a = np.array([r[0] for r in R]); b = np.array([r[1] for r in R]); g = 1.0 / np.array([r[2] for r in R])
    G = sp.coo_matrix((np.r_[g, g, -g, -g], (np.r_[a, b, a, b], np.r_[a, b, b, a])), shape=(n, n)).tocsr()
    inj = np.zeros(n)
    for k, v in I.items(): inj[k] -= v
    fixed = np.array(sorted(V)); vf = np.array([V[k] for k in fixed])
    free = np.setdiff1d(np.arange(n), fixed)
    Gff = G[free][:, free]; Gfd = G[free][:, fixed]
    v = np.zeros(n); v[fixed] = vf
    # A singular matrix (a node island with no source) or a non-finite result
    # makes every comparison against the limit false, so it must not pass:
    # fail outright, and check the solution conserves current.
    import warnings
    with warnings.catch_warnings():
        warnings.simplefilter("error", spla.MatrixRankWarning)
        warnings.simplefilter("error", RuntimeWarning)
        try:
            v[free] = spla.spsolve(Gff.tocsc(), inj[free] - Gfd @ vf)
        except Exception as e:
            sys.exit(f"ERROR {path} {net}: solve failed ({type(e).__name__}: {e})")
    if not np.all(np.isfinite(v)):
        sys.exit(f"ERROR {path} {net}: non-finite node voltages")
    res = (G @ v - inj)[free]
    if np.abs(res).max() > 1e-6 * max(np.abs(inj).sum(), 1e-6):    # 1 ppm of the load
        sys.exit(f"ERROR {path} {net}: residual {np.abs(res).max():.3e} A at a free node")
    cur = (v[a] - v[b]) * g * 1e3
    names = {i: k for k, i in idx.items()}
    out = -(G @ v - inj)[fixed] * 1e3                   # current each source delivers
    rr = np.array([r[2] for r in R])
    if couple:
        # sources are now the pad's own metal; a finger's supply is what
        # crosses its couplings from the pad into the macro
        solve.sources = [(names[k], (v[q] - v[k]) / rc * 1e3) for k, q, rc in couple]
        total = sum(o for _, o in solve.sources)
    else:
        solve.sources = [(names[k], o) for k, o in zip(fixed, out)]; total = out.sum()
    load = sum(I.values()) * 1e3
    if not np.isfinite(total) or abs(abs(total) - abs(load)) > 1e-6 * max(abs(load), 1e-3):
        sys.exit(f"ERROR {path} {net}: sources deliver {total} mA for a load of {load} mA")
    return [(names[x], names[y], c, r_) for x, y, c, r_ in zip(a, b, cur, rr)], sum(I.values()) * 1e3, total


RSQ = {}
for m in re.finditer(r"^LAYER (Metal\d)\s*$(.*?)^END \1", open(TLEF).read(), re.S | re.M):
    r_ = re.search(r"RESISTANCE RPERSQ ([\d.]+)", m.group(2))
    if r_: RSQ[m.group(1)] = float(r_.group(1))
PATCHES = collections.Counter()


def patch(idx, R, net):
    names = {i: k for k, i in idx.items()}
    pos = {}
    for i, k in names.items():
        m = NODE.match(k)                      # cell-pin (ITerm) nodes included
        if m: pos[i] = (m.group(1), int(m.group(2)) / DBU, int(m.group(3)) / DBU)
    extra = []
    # Metal1 is left alone: PDNSim carries rail current through the cells' own
    # pin shapes, whose nodes sit just outside the rail box.
    for lay in [l for l in RSQ if l != "Metal1"]:
        boxes = [bx for bx, _ in shapes.get((net, lay), [])]
        if not boxes: continue
        grid = Grid(boxes)
        inbox = collections.defaultdict(list); nodes_of = collections.defaultdict(list)
        for i, g in pos.items():
            if g[0] != lay: continue
            for b in grid.find(g[1], g[2]):
                inbox[i].append(b); nodes_of[b].append(i)
        adj = collections.defaultdict(set); radj = collections.defaultdict(list)
        for a_, b_, r_ in R:
            if a_ in inbox and b_ in inbox:
                adj[a_].add(b_); adj[b_].add(a_); radj[a_].append((b_, r_)); radj[b_].append((a_, r_))
        for bx, nodes in nodes_of.items():
            if len(nodes) < 2: continue
            B = boxes[bx]; vert = (B[3] - B[1]) >= (B[2] - B[0])
            w = (B[2] - B[0]) if vert else (B[3] - B[1])
            ax, tx = (2, 1) if vert else (1, 2)
            mid = (B[0] + B[2]) / 2 if vert else (B[1] + B[3]) / 2
            lane = sorted((i for i in nodes if abs(pos[i][tx] - mid) < 0.02), key=lambda i: pos[i][ax])
            def linked(u, v_):
                # a path between u and v_ inside the shape whose nodes all lie
                # between them along it: PDNSim models the metal there
                lo, hi = sorted((pos[u][ax], pos[v_][ax])); seen = {u}; front = [u]
                while front:
                    nxt = []
                    for x in front:
                        for y in adj[x]:
                            if y == v_: return True
                            if y in seen or y not in inbox or bx not in inbox[y] or not lo - 1e-6 <= pos[y][ax] <= hi + 1e-6: continue
                            seen.add(y); nxt.append(y)
                    front = nxt
                return False
            def reff(u, v_):
                # effective resistance between u and v_ through PDNSim's own
                # resistors (and links already added) inside this shape
                sub = [i for i in nodes]; ix_ = {k: j for j, k in enumerate(sub)}
                ea, eb, eg = [], [], []
                for x in sub:
                    for y, r_ in radj[x]:
                        if y in ix_ and ix_[x] < ix_[y]: ea.append(ix_[x]); eb.append(ix_[y]); eg.append(1.0 / r_)
                n_ = len(sub)
                if not ea: return float("inf")
                ea, eb, eg = np.array(ea), np.array(eb), np.array(eg)
                L = sp.coo_matrix((np.r_[eg, eg, -eg, -eg], (np.r_[ea, eb, ea, eb], np.r_[ea, eb, eb, ea])), shape=(n_, n_)).tocsr()
                nc, lab = sp.csgraph.connected_components(L != 0)
                if lab[ix_[u]] != lab[ix_[v_]]: return float("inf")
                keep = np.where(lab == lab[ix_[u]])[0]; mp = {k: j for j, k in enumerate(keep)}
                Ls = L[keep][:, keep].tocsc(); gnd = mp[ix_[v_]]
                fr = np.array([j for j in range(len(keep)) if j != gnd])
                rhs = np.zeros(len(fr)); su = int(np.where(fr == mp[ix_[u]])[0][0]); rhs[su] = 1.0
                return float(spla.spsolve(Ls[fr][:, fr], rhs)[su])
            for u, v_ in zip(lane, lane[1:]):
                if linked(u, v_): continue
                # PDNSim has no path through the shape between them. Size the
                # link so that, in parallel with whatever roundabout path it
                # does have (Reff), the pair sees the drawn metal's resistance
                # (EM review round 5: a full-width link next to a long but
                # real detour counted that metal twice).
                d = abs(pos[v_][ax] - pos[u][ax])
                rphys = max(RSQ[lay] * d / w, 1e-4); re_ = reff(u, v_)
                if re_ <= rphys * 1.001: continue
                rl = rphys if re_ == float("inf") else rphys * re_ / (re_ - rphys)
                extra.append((u, v_, rl)); adj[u].add(v_); adj[v_].add(u)
                radj[u].append((v_, rl)); radj[v_].append((u, rl))
                PATCHES[(net, lay)] += 1
    return extra


# IO pad model (--pad NET=csv from pad_net_export.py). The supply fingers are
# the core-side Metal2 pins of the DVSS/DVDD pad cell abutting the slot, so
# how they share the current is set by the pad's own metal, not by six ideal
# sources at one voltage (EM review, 18 Dec 2026: 2 mV of skew between
# fingers doubled one finger's current). The pad's net metal is rasterised on
# a PAD_H grid (Metal2-Metal5, sheet resistance from the techlef; Via2-Via4
# at their per-cut resistance, cuts counted per pixel), and each of PDNSim's
# finger sources becomes links from its node to every pad top-edge Metal2
# pixel across the finger. The pad is held at the source voltage at:
#   bond  its Metal5 under the pad opening only;
#   ring  the opening and the ends of its Metal3-Metal5 rails at both sides,
#         where the pad ring continues.
# Bond is the physical case on the ACE padring: W07 dvss and W08 dvdd are the
# only supply pads on their rails (the ring is broken south of them and feeds
# only IO cells to the north), so nothing else holds the rail ends. Ring is a
# sensitivity, not a bound: holding only one rail end reads higher than
# either (top fingers 1.16x VSS / 1.14x VDD in stress, EM review round 4).
# The IO cells on the ring draw from the pad's north end, which offloads the
# top fingers, so bond-only is pessimistic there. Metal1/Via1 inside the pad are left out. The west pads are placed
# rotated (orientation E), so pad x runs against macro y: y = C - x, with C
# fitted to the fingers. Macro x = 0 is the pad's top edge.
PAD_H = 0.5
PAD_CACHE = {}


def pad_mesh(path):
    if path in PAD_CACHE: return PAD_CACHE[path]
    rows = list(csv.reader(open(path)))
    h = PAD_H
    wires = [(r[1], *map(float, r[2:6])) for r in rows if r[0] == "wire"]
    cuts = [(r[1], *map(float, r[2:6])) for r in rows if r[0] == "via"]
    bond = [tuple(map(float, r[1:5])) for r in rows if r[0] == "bond"]
    xmax = max(w[3] for w in wires); ymax = max(w[4] for w in wires)
    nx, ny = int(np.ceil(xmax / h)), int(np.ceil(ymax / h))
    lays = ["Metal2", "Metal3", "Metal4", "Metal5"]
    mask = {l: np.zeros((nx, ny), bool) for l in lays}
    for l, x1, y1, x2, y2 in wires:
        i0, i1 = int(np.ceil(x1 / h - 0.5)), int(np.floor(x2 / h - 0.5)) + 1
        j0, j1 = int(np.ceil(y1 / h - 0.5)), int(np.floor(y2 / h - 0.5)) + 1
        mask[l][max(i0, 0):i1, max(j0, 0):j1] = True
    ncut = {v: np.zeros((nx, ny)) for v in ("Via2", "Via3", "Via4")}
    for v, x1, y1, x2, y2 in cuts:
        i, j = int((x1 + x2) / 2 / h), int((y1 + y2) / 2 / h)
        if 0 <= i < nx and 0 <= j < ny: ncut[v][i, j] += 1
    fing = sorted((x1, x2) for l, x1, y1, x2, y2 in wires if l == "Metal2" and y2 >= ymax - 1e-6)
    m = dict(h=h, nx=nx, ny=ny, mask=mask, ncut=ncut, bond=bond, xmax=xmax, ymax=ymax, fing=fing, lays=lays)
    PAD_CACHE[path] = m
    return m


def pad_attach(idx, R, V, net, mode):
    """Add the pad's mesh to (idx, R, V); return [(macro node, pad node, R)]."""
    m = pad_mesh(PADS[net]); h, nx, ny = m["h"], m["nx"], m["ny"]
    # fit y = C - x to the fingers (merge the pad's finger rectangles first)
    pf = []
    for x1, x2 in m["fing"]:
        if pf and x1 <= pf[-1][1] + 1e-6: pf[-1][1] = max(pf[-1][1], x2)
        else: pf.append([x1, x2])
    mf = sorted(bx for bx, _ in fingers[net])
    if len(pf) != len(mf): raise SystemExit(f"pad {PADS[net]}: {len(pf)} fingers, macro has {len(mf)}")
    C = mf[0][1] + pf[-1][1]
    for (fx1, fx2), bx in zip(reversed(pf), mf):
        if abs((C - fx2) - bx[1]) > 0.02 or abs((C - fx1) - bx[3]) > 0.02:
            raise SystemExit(f"pad {PADS[net]}: fingers do not line up with the macro's (C {C})")
    base = len(idx); node = {}
    for l in m["lays"]:
        ii, jj = np.nonzero(m["mask"][l])
        for i, j in zip(ii, jj):
            node[(l, i, j)] = len(idx); idx[f"Pad_{l}_{i}_{j}"] = len(idx)
    rsq = RSQ
    for l in m["lays"]:
        mk = m["mask"][l]; g = rsq[l]
        for di, dj in ((1, 0), (0, 1)):
            both = mk[:nx - di, :ny - dj] & mk[di:, dj:]
            for i, j in zip(*np.nonzero(both)):
                R.append((node[(l, i, j)], node[(l, i + di, j + dj)], g))
    for v, (lo, hi) in (("Via2", ("Metal2", "Metal3")), ("Via3", ("Metal3", "Metal4")), ("Via4", ("Metal4", "Metal5"))):
        nc = m["ncut"][v]
        ok = (nc > 0) & m["mask"][lo] & m["mask"][hi]
        for i, j in zip(*np.nonzero(ok)):
            R.append((node[(lo, i, j)], node[(hi, i, j)], RCUT[v] / nc[i, j]))
    v0 = next(iter(V.values()))
    held = set()
    for bx1, by1, bx2, by2 in m["bond"]:
        for (l, i, j), k in node.items():
            if l == "Metal5" and bx1 <= (i + .5) * h <= bx2 and by1 <= (j + .5) * h <= by2: held.add(k)
    if mode == "ring":
        for (l, i, j), k in node.items():
            xc = (i + .5) * h
            if l != "Metal2" and (xc < h or xc > m["xmax"] - h): held.add(k)
    if not held: raise SystemExit(f"pad {PADS[net]}: nothing to hold in mode {mode}")
    names = {i: k for k, i in idx.items()}
    couple = []
    jt = ny - 1
    for k in list(V):
        g = geo(names[k])
        if not g: continue
        # PDNSim gives each finger one source node; link it to every pad
        # top-edge Metal2 pixel across that finger (the two fingers abut
        # along their whole height), not to one pixel, which would add a
        # spreading resistance (~0.1 ohm) that evens the fingers out
        # (EM review round 3).
        bx = next((b for b, _ in fingers[net] if b[1] - .01 <= g[2] <= b[3] + .01), None)
        if bx is None: raise SystemExit(f"pad {PADS[net]}: source {names[k]} is on no finger")
        lo_, hi_ = C - bx[3], C - bx[1]
        cand = [i2 for i2 in range(nx) if ("Metal2", i2, jt) in node and lo_ <= (i2 + .5) * h <= hi_]
        if not cand: raise SystemExit(f"pad {PADS[net]}: no pad Metal2 beside source {names[k]}")
        rc = 1e-4 * len(cand)
        for i2 in cand:
            q = node[("Metal2", i2, jt)]
            R.append((k, q, rc)); couple.append((k, q, rc))
        del V[k]
    for k in held: V[k] = v0
    return couple


def geo(name):
    m = NODE.match(name)
    if not m or name.startswith("ITerm"): return None
    return m.group(1), int(m.group(2)) / DBU, int(m.group(3)) / DBU


def inside(bx, x, y, e=0.01):
    return bx[0] - e <= x <= bx[2] + e and bx[1] - e <= y <= bx[3] + e


shapes = collections.defaultdict(list); vias = collections.defaultdict(list); fingers = collections.defaultdict(list)
for net, kind, lay, x1, y1, x2, y2, cuts in csv.reader(open(f"{D}/shapes.csv")):
    bx = tuple(int(v) / DBU for v in (x1, y1, x2, y2))
    {"wire": shapes, "via": vias, "finger": fingers}[kind][(net, lay) if kind != "finger" else net].append((bx, int(cuts)))


class Grid:
    """Point-in-box lookup on a coarse grid of buckets."""
    def __init__(self, boxes, cell=20.0):
        self.c, self.b, self.boxes = cell, collections.defaultdict(list), boxes
        for i, bx in enumerate(boxes):
            for gx in range(int(bx[0] // cell), int(bx[2] // cell) + 1):
                for gy in range(int(bx[1] // cell), int(bx[3] // cell) + 1):
                    self.b[(gx, gy)].append(i)

    def find(self, x, y, e=0.01):
        return [i for i in self.b.get((int(x // self.c), int(y // self.c)), ()) if inside(self.boxes[i], x, y, e)]


INSTS = Grid([tuple(int(v) / DBU for v in r[1:5]) for r in csv.reader(open(f"{D}/insts.csv"))]) \
    if os.path.exists(f"{D}/insts.csv") else None


def pieces(boxes):
    """Union-find of touching/overlapping boxes -> list of lists of box indices."""
    par = list(range(len(boxes)))

    def f(i):
        while par[i] != i: par[i] = par[par[i]]; i = par[i]
        return i
    order = sorted(range(len(boxes)), key=lambda i: boxes[i][0])
    for p_, i in enumerate(order):
        bi = boxes[i]
        for j in order[p_ + 1:]:
            bj = boxes[j]
            if bj[0] > bi[2] + 1e-6: break
            if bi[1] <= bj[3] + 1e-6 and bj[1] <= bi[3] + 1e-6: par[f(i)] = f(j)
    out = collections.defaultdict(list)
    for i in range(len(boxes)): out[f(i)].append(i)
    return list(out.values())


def section_check(boxes, segs, jl):
    """Worst cross-section of one piece of metal. boxes: the piece's shapes;
    segs: (x0, y0, x1, y1, mA) branches inside it. Returns rows."""
    import bisect
    rows = []
    for vert in (True, False):
        # axis a = flow direction, axis t = across the flow
        A0, A1, T0, T1 = (1, 3, 0, 2) if vert else (0, 2, 1, 3)
        br = [(min(s_[1], s_[3]) if vert else min(s_[0], s_[2]), max(s_[1], s_[3]) if vert else max(s_[0], s_[2]),
               s_[0] if vert else s_[1], (s_[4] if (s_[3] > s_[1] if vert else s_[2] > s_[0]) else -s_[4]))
              for s_ in segs if (abs(s_[3] - s_[1]) >= abs(s_[2] - s_[0])) == vert and
              (abs(s_[3] - s_[1]) if vert else abs(s_[2] - s_[0])) > 1e-9]
        if not br: continue
        edges = sorted({bx[A0] for bx in boxes} | {bx[A1] for bx in boxes})
        for k in range(len(edges) - 1):
            lo, hi = edges[k], edges[k + 1]
            if hi - lo < 1e-9: continue
            # the piece's cross-section in this band: merged intervals across t
            iv = sorted((bx[T0], bx[T1]) for bx in boxes if bx[A0] <= lo + 1e-9 and bx[A1] >= hi - 1e-9)
            if not iv: continue
            m = [list(iv[0])]
            for t0, t1 in iv[1:]:
                if t0 <= m[-1][1] + 1e-9: m[-1][1] = max(m[-1][1], t1)
                else: m.append([t0, t1])
            starts = [v[0] for v in m]
            ev = collections.defaultdict(list)
            for a0, a1, t, f in br:
                if a1 <= lo or a0 >= hi: continue
                q = bisect.bisect_right(starts, t + 1e-6) - 1
                if q < 0: q = 0
                ev[q].append((max(a0, lo), f)); ev[q].append((min(a1, hi), -f))
            for q, e in ev.items():
                e.sort()
                w = m[q][1] - m[q][0]; run, best, at = 0.0, 0.0, None
                for n, (p, f) in enumerate(e):
                    run += f
                    if n + 1 < len(e) and e[n + 1][0] > p and abs(run) > best:
                        best, at = abs(run), (p + e[n + 1][0]) / 2
                if best > 0:
                    where = (f"x {m[q][0]:.2f}-{m[q][1]:.2f} y={at:.2f} (vertical flow)" if vert
                             else f"y {m[q][0]:.2f}-{m[q][1]:.2f} x={at:.2f} (horizontal flow)")
                    rows.append((best / (jl * w), where, best, f"w {w:.2f}, lim {jl * w:.2f} mA"))
    return rows

rows, uncovered, fails = [], collections.Counter(), 0
inst_max = collections.defaultdict(float)
if SCALE != 1.0: print(f"currents scaled by {SCALE}")
for mode, net in [(m_, n_) for m_ in PAD_MODES for n_ in ("VDD", "VSS")]:
    n_rows0 = len(rows); first = mode == PAD_MODES[0]
    br0, _, _ = solve(f"{D}/{net}.sp") if first else ([], 0, 0)   # PDNSim's model as written
    PATCHES.clear()
    br, load, src = solve(f"{D}/{net}.sp", net, mode)   # with its gaps patched (and the pad)
    pn = {k[1]: v for k, v in PATCHES.items() if k[0] == net}
    if pn and first: print(f"  {net}: model links added inside continuous shapes: {pn}")
    tag = f" [pad {mode}]" if mode else ""
    print(f"{net}{tag}: load {abs(load):.3f} mA, sources {abs(src):.3f} mA, {len(br)} branches")
    # Consistency with PDNSim's own EM report (magnitudes, same branches), unscaled.
    pd = {}
    for l0, x0, y0, l1, x1, y1, c in list(csv.reader(open(f"{D}/em_{net}.rpt")))[1:]:
        pd[(l0, round(float(x0), 2), round(float(y0), 2), l1, round(float(x1), 2), round(float(y1), 2))] = abs(float(c)) * 1e3
    diffs = []
    for n1, n2, c, ohm in br0:
        g1, g2 = geo(n1), geo(n2)
        if not g1 or not g2: continue
        k = (g1[0], round(g1[1], 2), round(g1[2], 2), g2[0], round(g2[1], 2), round(g2[2], 2))
        if k in pd and max(pd[k], abs(c)) > 0.5: diffs.append(abs(pd[k] - abs(c)) / max(pd[k], abs(c)))
    wires = collections.defaultdict(list); vseg = collections.defaultdict(list)
    for n1, n2, c, ohm in br:
        g1, g2 = geo(n1), geo(n2)
        if not g1 or not g2: continue
        c *= SCALE
        if BOX and not (inside(BOX, g1[1], g1[2]) or inside(BOX, g2[1], g2[2])): continue
        if g1[0] == g2[0]: wires[g1[0]].append((g1[1], g1[2], g2[1], g2[2], c))
        else:
            key = tuple(sorted((g1[0], g2[0]), key=lambda s: int(s[-1])))
            vseg[CUT[key]].append((g1[1], g1[2], g2[1], g2[2], c, ohm))
    if diffs and first: print(f"  unpatched solve vs PDNSim EM report: {len(diffs)} branches > 0.5 mA, max rel diff {max(diffs):.3f}")
    # Fingers: current delivered by the sources in each finger's span.
    if fingers[net]:
        per = collections.Counter(); stray = 0.0
        for name, o in solve.sources:
            g = geo(name)
            hit = next((i for i, (bx, _) in enumerate(fingers[net]) if g and g[1] <= bx[2] + 0.01 and bx[1] - 0.01 <= g[2] <= bx[3] + 0.01), None)
            if hit is None: stray += abs(o)
            else: per[hit] += o * SCALE
        for i, (bx, _) in enumerate(fingers[net]):
            h = bx[3] - bx[1]; lim = J["Metal2"] * h
            rows.append((abs(per[i]) / lim, net, "finger", f"y {bx[1]:.2f}-{bx[3]:.2f}", abs(per[i]), f"Metal2 h {h:.2f}, lim {lim:.2f} mA"))
        if stray > 0.01:
            print(f"  ERROR: {stray:.3f} mA from sources outside every finger"); fails += 1
    # Wires: merge touching same-net shapes per layer into pieces of metal and
    # check each piece's cross-sections.
    for lay, segs in wires.items():
        if lay not in J: continue
        boxes = [bx for bx, _ in shapes[(net, lay)]]
        grid = Grid(boxes)
        pcs = pieces(boxes); piece_of = {}
        for pi, members in enumerate(pcs):
            for i in members: piece_of[i] = pi
        per = collections.defaultdict(list)
        for s_ in segs:
            h1 = grid.find(s_[0], s_[1]); h2 = set(grid.find(s_[2], s_[3]))
            pc = next((piece_of[i] for i in h1 if any(piece_of[j] == piece_of[i] for j in h2)), None)
            if pc is None:
                if abs(s_[4]) <= 0.01: continue
                if INSTS and INSTS.find(s_[0], s_[1], 0.05) and INSTS.find(s_[2], s_[3], 0.05):
                    inst_max[(net, lay)] = max(inst_max[(net, lay)], abs(s_[4]))
                else:
                    uncovered[(net, lay)] += 1
                continue
            per[pc].append(s_)
        for pc, ss in per.items():
            for r in section_check([boxes[i] for i in pcs[pc]], ss, J[lay]):
                rows.append((r[0], net, lay, r[1], r[2], r[3]))
    # Vias: PDNSim lumps the cuts between two grid nodes into one branch of
    # R = per-cut resistance / cuts, so each branch's cut count is exact.
    for cl, segs in vseg.items():
        for x0, y0, x1, y1, c, ohm in segs:
            if abs(c) < 0.01: continue
            n = RCUT[cl] / ohm
            rows.append((abs(c) / (n * LIMCUT[cl]), net, cl, f"{x0:.2f},{y0:.2f}->{x1:.2f},{y1:.2f}", abs(c),
                         f"{n:.0f} cuts, lim {n * LIMCUT[cl]:.2f} mA"))
    if mode:
        for q in range(n_rows0, len(rows)):
            r = rows[q]; rows[q] = (r[0], r[1], r[2], r[3] + tag, *r[4:])

rows.sort(key=lambda r: -r[0])
worst = {}
for r in rows: worst.setdefault((r[1], r[2]), r)
print("worst per net and layer:")
for k in sorted(worst):
    r = worst[k]; print(f"  {r[1]} {r[2]:7s} {r[0]:5.2f}x  {r[4]:6.2f} mA  {r[3]}  ({r[5]})")
print(f"top {TOP}:")
for r in rows[:TOP]: print(f"  {r[0]:5.2f}x {r[1]} {r[2]:7s} {r[4]:6.2f} mA  {r[3]}  ({r[5]})")
if inst_max:
    print("inside instances (cell/macro pin metal, library-covered), largest branch:",
          {f"{k[0]} {k[1]}": round(v, 3) for k, v in inst_max.items()})
if uncovered:
    print("ERROR: branches > 0.01 mA in no grid shape and no instance:", dict(uncovered)); fails += 1
over = [r for r in rows if r[0] > LIMIT]
print(f"over {LIMIT:.2f}x: {len(over)}   over 0.8x: {sum(1 for r in rows if r[0] > .8)}")
sys.exit(1 if over or fails else 0)
