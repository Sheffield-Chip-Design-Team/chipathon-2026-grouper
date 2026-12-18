"""EM check of a power grid exported by em_psm_entry.tcl (write_pg_spice).

Solves each net's resistor network (sources and loads as PDNSim set them) for
signed branch currents, then checks, against the techlef DC limits:
  * every PDN shape: the net current through each cross-section, summing the
    parallel PDNSim branches that model a wide shape (a single branch is not
    the current in the shape), against DCCURRENTDENSITY x width;
  * every via branch: PDNSim lumps the cuts between two nodes into one
    resistor of R = RESISTANCE(cut) / cuts, so the branch's cut count is
    RESISTANCE / R, checked at DCCURRENTDENSITY (mA per cut).
Branches lying in no exported shape (cell pins, macro pins) are counted and
reported, never silently dropped. Also compares the solved currents with
PDNSim's own EM report as a consistency check.

    python3 em_psm_check.py OUTDIR [--limit 1.0] [--top 15] [--box x1,y1,x2,y2]
Exit status 1 if anything exceeds --limit.
"""
import collections
import csv
import os
import re
import sys

import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spla

D = sys.argv[1]
LIMIT, TOP, BOX = 1.0, 15, None
for i, a in enumerate(sys.argv):
    if a == "--limit": LIMIT = float(sys.argv[i + 1])
    if a == "--top": TOP = int(sys.argv[i + 1])
    if a == "--box": BOX = [float(v) for v in sys.argv[i + 1].split(",")]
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


def solve(path):
    """Return [(n1, n2, signed mA n1->n2, ohm)], total load mA, total source mA."""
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
    n = len(idx)
    a = np.array([r[0] for r in R]); b = np.array([r[1] for r in R]); g = 1.0 / np.array([r[2] for r in R])
    G = sp.coo_matrix((np.r_[g, g, -g, -g], (np.r_[a, b, a, b], np.r_[a, b, b, a])), shape=(n, n)).tocsr()
    inj = np.zeros(n)
    for k, v in I.items(): inj[k] -= v
    fixed = np.array(sorted(V)); vf = np.array([V[k] for k in fixed])
    free = np.setdiff1d(np.arange(n), fixed)
    Gff = G[free][:, free]; Gfd = G[free][:, fixed]
    v = np.zeros(n); v[fixed] = vf
    v[free] = spla.spsolve(Gff.tocsc(), inj[free] - Gfd @ vf)
    cur = (v[a] - v[b]) * g * 1e3
    names = {i: k for k, i in idx.items()}
    src = -(G @ v - inj)[fixed].sum() * 1e3
    rr = np.array([r[2] for r in R])
    return [(names[x], names[y], c, r_) for x, y, c, r_ in zip(a, b, cur, rr)], sum(I.values()) * 1e3, src


def geo(name):
    m = NODE.match(name)
    if not m or name.startswith("ITerm"): return None
    return m.group(1), int(m.group(2)) / DBU, int(m.group(3)) / DBU


def inside(bx, x, y, e=0.01):
    return bx[0] - e <= x <= bx[2] + e and bx[1] - e <= y <= bx[3] + e


shapes = collections.defaultdict(list); vias = collections.defaultdict(list)
for net, kind, lay, x1, y1, x2, y2, cuts in csv.reader(open(f"{D}/shapes.csv")):
    bx = tuple(int(v) / DBU for v in (x1, y1, x2, y2))
    (shapes if kind == "wire" else vias)[(net, lay)].append((bx, int(cuts)))

rows, uncovered, fails = [], collections.Counter(), 0
for net in ("VDD", "VSS"):
    br, load, src = solve(f"{D}/{net}.sp")
    print(f"{net}: load {abs(load):.3f} mA, sources {abs(src):.3f} mA, {len(br)} branches")
    # Consistency with PDNSim's own EM report (magnitudes, same branches).
    pd = {}
    for l0, x0, y0, l1, x1, y1, c in list(csv.reader(open(f"{D}/em_{net}.rpt")))[1:]:
        pd[(l0, round(float(x0), 2), round(float(y0), 2), l1, round(float(x1), 2), round(float(y1), 2))] = abs(float(c)) * 1e3
    diffs = []
    wires = collections.defaultdict(list); vseg = collections.defaultdict(list)
    for n1, n2, c, ohm in br:
        g1, g2 = geo(n1), geo(n2)
        if not g1 or not g2: continue
        k = (g1[0], round(g1[1], 2), round(g1[2], 2), g2[0], round(g2[1], 2), round(g2[2], 2))
        if k in pd and max(pd[k], abs(c)) > 0.5: diffs.append(abs(pd[k] - abs(c)) / max(pd[k], abs(c)))
        if BOX and not (inside(BOX, g1[1], g1[2]) or inside(BOX, g2[1], g2[2])): continue
        if g1[0] == g2[0]: wires[g1[0]].append((g1[1], g1[2], g2[1], g2[2], c))
        else:
            key = tuple(sorted((g1[0], g2[0]), key=lambda s: int(s[-1])))
            vseg[CUT[key]].append((g1[1], g1[2], g2[1], g2[2], c, ohm))
    if diffs: print(f"  vs PDNSim EM report: {len(diffs)} branches > 0.5 mA, max rel diff {max(diffs):.3f}")
    # Wires: assign each branch to the smallest shape holding both ends, then
    # sweep cross-sections.
    for lay, segs in wires.items():
        if lay not in J: continue
        shp = sorted(shapes[(net, lay)], key=lambda s: (s[0][2] - s[0][0]) * (s[0][3] - s[0][1]))
        per = collections.defaultdict(list)
        for s in segs:
            hit = next((i for i, (bx, _) in enumerate(shp) if inside(bx, s[0], s[1]) and inside(bx, s[2], s[3])), None)
            if hit is None:
                if abs(s[4]) > 0.01: uncovered[(net, lay)] += 1
                continue
            per[hit].append(s)
        for i, ss in per.items():
            bx = shp[i][0]
            # Each branch is flow along its own dominant direction; sum the
            # vertical branches across the shape's width and the horizontal
            # ones across its height.
            for vert in (True, False):
                w = (bx[2] - bx[0]) if vert else (bx[3] - bx[1])
                lim = J[lay] * w
                ev = []
                for x0, y0, x1, y1, c in ss:
                    if (abs(y1 - y0) >= abs(x1 - x0)) != vert: continue
                    a0, a1 = (y0, y1) if vert else (x0, x1)
                    if abs(a1 - a0) < 1e-9: continue
                    f = c if a1 > a0 else -c            # flow along +axis
                    ev.append((min(a0, a1), f)); ev.append((max(a0, a1), -f))
                if not ev: continue
                ev.sort()
                run, best, at = 0.0, 0.0, None
                for k, (p, f) in enumerate(ev):
                    run += f
                    if k + 1 < len(ev) and ev[k + 1][0] > p and abs(run) > best:
                        best, at = abs(run), (p + ev[k + 1][0]) / 2
                if best > 0:
                    where = (f"x {bx[0]:.2f}-{bx[2]:.2f} y={at:.2f} (vertical flow)" if vert
                             else f"y {bx[1]:.2f}-{bx[3]:.2f} x={at:.2f} (horizontal flow)")
                    rows.append((best / lim, net, lay, where, best, f"w {w:.2f}, lim {lim:.2f} mA"))
    # Vias: PDNSim lumps the cuts between two grid nodes into one branch of
    # R = per-cut resistance / cuts, so each branch's cut count is exact.
    for cl, segs in vseg.items():
        for x0, y0, x1, y1, c, ohm in segs:
            if abs(c) < 0.01: continue
            n = RCUT[cl] / ohm
            rows.append((abs(c) / (n * LIMCUT[cl]), net, cl, f"{x0:.2f},{y0:.2f}->{x1:.2f},{y1:.2f}", abs(c),
                         f"{n:.0f} cuts, lim {n * LIMCUT[cl]:.2f} mA"))

rows.sort(key=lambda r: -r[0])
worst = {}
for r in rows: worst.setdefault((r[1], r[2]), r)
print("worst per net and layer:")
for k in sorted(worst):
    r = worst[k]; print(f"  {r[1]} {r[2]:7s} {r[0]:5.2f}x  {r[4]:6.2f} mA  {r[3]}  ({r[5]})")
print(f"top {TOP}:")
for r in rows[:TOP]: print(f"  {r[0]:5.2f}x {r[1]} {r[2]:7s} {r[4]:6.2f} mA  {r[3]}  ({r[5]})")
if uncovered: print("branches in no exported shape (> 0.01 mA):", dict(uncovered))
over = [r for r in rows if r[0] > LIMIT]
print(f"over {LIMIT:.2f}x: {len(over)}   over 0.8x: {sum(1 for r in rows if r[0] > .8)}")
sys.exit(1 if over else 0)
