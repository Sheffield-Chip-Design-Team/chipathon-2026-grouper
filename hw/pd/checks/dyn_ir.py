"""Dynamic (time-domain) IR drop on the PDNSim grid.

Static IR (PSM, LibreLane) spreads each cell's average current over the whole
cycle. Here the same per-cell average current is drawn only inside that cell's
switching window from STA, so the grid sees the real bursts, and the on-die
decoupling (fill-cap cells, between each one's VDD and VSS pin nodes) supplies
the fast edges. VDD and VSS are solved together, backward Euler, two cycles
(the second is reported, so the decap starts from a periodic state).

    dyn_ir.py EMDIR WINDOWS.csv [--mode spread|early] [--dt 0.05] [--period 100]
              [--cfill 1.23e-15] [--no-decap] [--out PREFIX]

EMDIR      an em_psm_run.sh output processed by em_sp_pin1 + em_sp_macro:
           VDD.sp, VSS.sp (I<k> = instance row k of insts.csv, Imacro_* = SRAM
           pin nodes), insts.csv, all from the same odb as WINDOWS.csv.
WINDOWS    name,master,tmin,tmax,slew per instance in odb order (ns), from STA.
--mode     spread: a data cell's charge is spread evenly over [tmin, tmax+slew];
           early:  all of it in a 2-slew pulse at tmin (pessimistic: every
           cell's charge in its earliest arrival).
           Clock-tree cells (clkbuf/clkinv/icg) put half their charge at each
           clock edge; flops and SRAMs all of theirs after the rising edge.
--cfill    decap per fill-cap width unit (F): 1.23 fF, ngspice on fillcap_4/64
           with the PDK typical models (4.92 fF / 78.7 fF).
Each cell's average current is the netlist's DC value (PSM's, from the EM
case's activity and corner), so the cycle average equals static IR exactly.
"""
import argparse, collections, csv, re, sys, time
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as sla

ap = argparse.ArgumentParser()
ap.add_argument("emdir"); ap.add_argument("windows")
ap.add_argument("--mode", default="spread", choices=["spread", "early"])
ap.add_argument("--dt", type=float, default=0.1)
ap.add_argument("--period", type=float, default=100.0)
ap.add_argument("--cfill", type=float, default=1.23e-15)
ap.add_argument("--no-decap", action="store_true")
ap.add_argument("--nwell-std", type=float, default=0.0, help="N-well junction pF under std cells")
ap.add_argument("--nwell-sram", type=float, default=0.0, help="N-well junction pF inside the SRAM macros")
ap.add_argument("--netcap", default=None, help="name,cap_pF per driving instance (SPEF wire + load pin caps)")
ap.add_argument("--cint-frac", type=float, default=0.5,
                help="share of each instance's switched-node capacitance that is not switching in a cycle "
                     "and so sits between the rails as decoupling (1 - toggle rate; stress = 0.5)")
ap.add_argument("--out", default=None)
ap.add_argument("--probe", default=None,
                help="file of instance names: save each one's supply collapse (VDD drop + VSS bounce) "
                     "over the second cycle to OUT_probe.npz")
a = ap.parse_args()
T = a.period; DT = a.dt; NB = int(round(T / DT))

# ---- grid ---------------------------------------------------------------
idx = {}
def node(n):
    i = idx.get(n)
    if i is None: i = idx[n] = len(idx)
    return i
rows, cols, vals = [], [], []
fixed = {}
src = {"VDD": {}, "VSS": {}}            # instance row -> node index
macro_src = {"VDD": [], "VSS": []}      # (node index, amps, x, y)
for net in ("VDD", "VSS"):
    for line in open(f"{a.emdir}/{net}.sp"):
        t = line.split()
        if not t: continue
        k = t[0]
        if k[0] == "R":
            i, j = node(net + ":" + t[1]), node(net + ":" + t[2])
            g = 1.0 / float(t[3].split("=")[1])
            rows += [i, j, i, j]; cols += [i, j, j, i]; vals += [g, g, -g, -g]
        elif k[0] == "V":
            fixed[node(net + ":" + t[1])] = 0.0          # unknowns are drops
        elif k.startswith("Imacro"):
            m = re.match(r"\w+?_Metal\d+_(\d+)_(\d+)", t[1])
            macro_src[net].append((node(net + ":" + t[1]), abs(float(t[4])), int(m.group(1)), int(m.group(2))))
        elif k[0] == "I":
            src[net][int(k[1:])] = (node(net + ":" + t[1]), abs(float(t[4])))
N = len(idx)
G = sp.csr_matrix((vals, (rows, cols)), shape=(N, N))
print(f"grid: {N} nodes, {len(vals)//4} resistors, {len(fixed)} source nodes")

insts = [r for r in csv.reader(open(f"{a.emdir}/insts.csv"))]
win = list(csv.DictReader(open(a.windows)))
if len(win) != len(insts): sys.exit(f"ERROR: {len(win)} windows vs {len(insts)} instances")
for k, (w, r) in enumerate(zip(win, insts)):
    if w["master"] != r[0]: sys.exit(f"ERROR: row {k}: {w['master']} vs {r[0]} (different odb order)")

# ---- per-instance current shape -----------------------------------------
def f(x, d=None):
    try: return float(x)
    except ValueError: return d
tb = np.arange(NB) * DT
def pulse(t0, t1):
    """fraction of charge per bin for an even spread over [t0, t1) (wraps)"""
    t1 = max(t1, t0 + 2 * DT)
    w = np.zeros(NB)
    a0, a1 = t0 % T, t0 % T + (t1 - t0)
    for b in range(int(a0 // DT), int(np.ceil(a1 / DT))):
        lo, hi = max(a0, b * DT), min(a1, (b + 1) * DT)
        if hi > lo: w[b % NB] += (hi - lo)
    return w / w.sum()
CLK = re.compile(r"__(clkbuf|clkinv|icgt)")
SEQ = re.compile(r"__(dff|sdff|latq|latrnq|latsnq)")
shapes = {}                              # cache by rounded window
def q(v):                                 # windows are binned at DT anyway
    return round(v / DT) * DT
def shape_of(w):
    m = w["master"]; lo, hi, sl = f(w["tmin"]), f(w["tmax"]), f(w["slew"], 0.0) or 0.1
    if lo is not None and hi is not None: lo, hi, sl = q(lo), q(hi), max(q(sl), DT)
    if lo is None or hi is None:
        return None                      # untimed (fill, tap, antenna, tie): constant
    if CLK.search(m):
        key = ("clk", lo, sl)
        if key not in shapes: shapes[key] = 0.5 * pulse(lo, lo + 2 * sl) + 0.5 * pulse(lo + T / 2, lo + T / 2 + 2 * sl)
    elif SEQ.search(m) or "sram" in m:
        key = ("seq", lo, hi, sl)
        if key not in shapes: shapes[key] = pulse(lo - sl, hi + sl)
    elif a.mode == "early":
        key = ("early", lo, sl)
        if key not in shapes: shapes[key] = pulse(lo, lo + 2 * sl)
    else:
        key = ("spread", lo, hi, sl)
        if key not in shapes: shapes[key] = pulse(lo, hi + sl)
    return key

# current matrix: per (net,node) a waveform = sum of instance avg * T * shape
groups = collections.defaultdict(lambda: np.zeros(NB))   # shape key -> nodes accumulate below
load = collections.defaultdict(float)                     # (node, key) -> avg amps
const = np.zeros(N)
untimed = timed = 0.0
for k, w in enumerate(win):
    key = shape_of(w)
    for net in ("VDD", "VSS"):
        if k not in src[net]: continue
        n, amps = src[net][k]
        if key is None: const[n] += amps; untimed += amps if net == "VDD" else 0
        else: load[(n, key)] += amps; timed += amps if net == "VDD" else 0
# SRAMs: their Imacro shares follow the owning macro's window
sram = [(k, r) for k, r in enumerate(insts) if "sram" in r[0]]
for net in ("VDD", "VSS"):
    for n, amps, x, y in macro_src[net]:
        own = [k for k, r in sram if int(r[1]) <= x <= int(r[3]) and int(r[2]) <= y <= int(r[4])]
        if not own: sys.exit(f"ERROR: macro source node at {x},{y} outside every SRAM")
        key = shape_of(win[own[0]])
        load[(n, key)] += amps
        timed += amps if net == "VDD" else 0
keys = sorted({k for _, k in load}, key=str)
kpos = {k: i for i, k in enumerate(keys)}
S = np.array([shapes[k] for k in keys])                  # (K, NB), each row sums to 1
lr, lc, lv = [], [], []
for (n, k), amps in load.items(): lr.append(n); lc.append(kpos[k]); lv.append(amps * NB)   # avg*T*shape/DT
L = sp.csr_matrix((lv, (lr, lc)), shape=(N, len(keys)))
print(f"load VDD: {timed*1e3:.2f} mA timed + {untimed*1e3:.3f} mA constant; {len(keys)} distinct windows, mode {a.mode}")

# ---- decap ---------------------------------------------------------------
cr, cc, cv = [], [], []
ctot = 0.0
if not a.no_decap:
    for k, r in enumerate(insts):
        m = re.search(r"__fillcap_(\d+)$", r[0])
        if not m or k not in src["VDD"] or k not in src["VSS"]: continue
        c = int(m.group(1)) * a.cfill; ctot += c
        i, j = src["VDD"][k][0], src["VSS"][k][0]
        cr += [i, j, i, j]; cc += [i, j, j, i]; cv += [c, c, c, c]
cfill_tot = ctot
cint_tot = 0.0
if a.netcap and not a.no_decap:
    ncap = {}
    for l in open(a.netcap):
        n, c = l.rsplit(",", 1); ncap[n.replace("\\", "")] = float(c) * 1e-12   # SPEF escapes . and []
    for k, w in enumerate(win):
        c = ncap.get(w["name"])
        if not c or k not in src["VDD"] or k not in src["VSS"]: continue
        c *= a.cint_frac; cint_tot += c; ctot += c
        i, j = src["VDD"][k][0], src["VSS"][k][0]
        cr += [i, j, i, j]; cc += [i, j, j, i]; cv += [c, c, c, c]   # both unknowns are drops: the cap sees VDD-VSS = V - (dV + dS)
# N-well to substrate junction (VDD-VSS), from the GDS Nwell area and perimeter and
# the PDK diode_nw2ps_06v0 cj/cjsw at 3.6 V reverse bias: spread over the std cells
# by area, and over each SRAM's VDD/VSS pin-node pairs.
nw_std = nw_sram = 0.0
sram_pairs = []
if not a.no_decap and (a.nwell_std or a.nwell_sram):
    cells = [(k, (int(r[3]) - int(r[1])) * (int(r[4]) - int(r[2]))) for k, r in enumerate(insts)
             if "sram" not in r[0] and k in src["VDD"] and k in src["VSS"]]
    tot = sum(ar for _, ar in cells)
    for k, ar in cells:
        c = a.nwell_std * 1e-12 * ar / tot; nw_std += c
        i, j = src["VDD"][k][0], src["VSS"][k][0]
        cr += [i, j, i, j]; cc += [i, j, j, i]; cv += [c, c, c, c]
    for k, r in sram:
        box = lambda x, y: int(r[1]) <= x <= int(r[3]) and int(r[2]) <= y <= int(r[4])
        vd = [(n, x, y) for n, _, x, y in macro_src["VDD"] if box(x, y)]
        vs = np.array([(n, x, y) for n, _, x, y in macro_src["VSS"] if box(x, y)])
        if not vd or not len(vs): continue
        c = a.nwell_sram * 1e-12 / len(sram) / len(vd)
        for n, x, y in vd:
            j = int(vs[np.argmin((vs[:, 1] - x) ** 2 + (vs[:, 2] - y) ** 2), 0])
            cr += [n, j, n, j]; cc += [n, j, j, n]; cv += [c, c, c, c]; nw_sram += c
            sram_pairs.append((n, j))
ctot += nw_std + nw_sram
C = sp.csr_matrix((cv, (cr, cc)), shape=(N, N))
print(f"decap: N-well {nw_std*1e12:.1f} pF std cells + {nw_sram*1e12:.1f} pF SRAM")
print(f"decap: {cfill_tot*1e12:.1f} pF fill-cap cells + {cint_tot*1e12:.1f} pF non-switching cell/wire nodes")

# ---- solve ---------------------------------------------------------------
mask = np.ones(N, bool); mask[list(fixed)] = False; free = np.nonzero(mask)[0]
A = (G + C / (DT * 1e-9))[free][:, free].tocsc()
Cf = C[free][:, free].tocsr() / (DT * 1e-9)
t0 = time.time(); lu = sla.splu(A); print(f"factorised {len(free)} unknowns in {time.time()-t0:.0f} s")
# instance supply nodes (both nets) for the collapse measure
pairs = np.array([(src["VDD"][k][0], src["VSS"][k][0]) for k in range(len(insts)) if k in src["VDD"] and k in src["VSS"]])
x = np.zeros(N)
# static (cycle-average) reference
Gs = G[free][:, free].tocsc()
xs = np.zeros(N); xs[free] = sla.spsolve(Gs, (const + L @ S.mean(axis=1))[free])
isvdd = np.array([n.startswith("VDD:") for n in sorted(idx, key=idx.get)])
print(f"static check: VDD worst {xs[isvdd].max()*1e3:.2f} mV, VSS worst {xs[~isvdd].max()*1e3:.2f} mV, "
      f"collapse {(xs[pairs[:,0]]+xs[pairs[:,1]]).max()*1e3:.2f} mV")
probe_names, probe_pairs = [], []
if a.probe:
    want = set(l.strip() for l in open(a.probe) if l.strip())
    for k, w in enumerate(win):
        n = w["name"].replace("\\", "")
        if n in want and k in src["VDD"] and k in src["VSS"]:
            probe_names.append(n); probe_pairs.append((src["VDD"][k][0], src["VSS"][k][0]))
    print(f"probing {len(probe_names)} of {len(want)} instances")
    probe_pairs = np.array(probe_pairs, dtype=int); probe_wave = np.zeros((len(probe_names), NB), np.float32)
trace = []; worst = np.zeros(N); worst_pair = np.zeros(len(pairs)); tw = 0
for cyc in range(2):
    for b in range(NB):
        i_t = const + L @ S[:, b]
        rhs = i_t[free] + Cf @ x[free]
        x[free] = lu.solve(rhs)
        if cyc == 1:
            col = x[pairs[:, 0]] + x[pairs[:, 1]]
            np.maximum(worst_pair, col, out=worst_pair); np.maximum(worst, x, out=worst)
            if a.probe: probe_wave[:, b] = x[probe_pairs[:, 0]] + x[probe_pairs[:, 1]]
            sp_col = max((x[n] + x[j] for n, j in sram_pairs), default=0.0)
            trace.append((b * DT, (L @ S[:, b]).sum() / 2 + const.sum() / 2, x[isvdd].max(), x[~isvdd].max(), col.max(), sp_col))
tr = np.array(trace)
pk = tr[:, 4].argmax()
print(f"dynamic ({a.mode}): peak VDD drop {tr[:,2].max()*1e3:.2f} mV, VSS bounce {tr[:,3].max()*1e3:.2f} mV, "
      f"worst cell supply collapse {tr[:,4].max()*1e3:.2f} mV at t={tr[pk,0]:.2f} ns; "
      f"peak current {tr[:,1].max()*1e3:.1f} mA vs average {tr[:,1].mean()*1e3:.2f} mA; "
      f"SRAM pin-pair collapse {tr[:,5].max()*1e3:.2f} mV")
vi = np.nonzero(isvdd)[0]; wv = vi[worst[vi].argmax()]
nb = G[wv].nonzero()[1]
print(f"   worst VDD node {sorted(idx, key=idx.get)[wv]} {worst[wv]*1e3:.1f} mV, {len(nb)-1} neighbours, "
      f"decap {C[wv, wv]*1e12:.3f} pF, conductance to neighbours {G[wv, wv]:.2f} S")
top = np.argsort(-worst_pair)[:5]
names = {i: n for n, i in idx.items()}
for p in top:
    print(f"   collapse {worst_pair[p]*1e3:.2f} mV at {names[pairs[p,0]]}")
if a.out:
    np.savetxt(a.out + "_trace.csv", tr, delimiter=",", header="t_ns,current_A,vdd_drop_V,vss_bounce_V,collapse_V,sram_collapse_V", comments="")
    print(f"wrote {a.out}_trace.csv")
    if a.probe:
        np.savez_compressed(a.out + "_probe.npz", names=np.array(probe_names), wave=probe_wave, dt=DT)
        print(f"wrote {a.out}_probe.npz")
