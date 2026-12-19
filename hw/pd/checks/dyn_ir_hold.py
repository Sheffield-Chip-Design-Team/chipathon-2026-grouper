"""Hold slack under dynamic supply droop, per path.

    dyn_ir_hold.py HOLD.json PROBE.npz VFIT.json [--vnom 3.6] [--sweep-async-clocks jtag_tck]

HOLD.json   OpenSTA `report_checks -path_delay min -format json` (min_ff), sign-off derate included.
PROBE.npz   dyn_ir.py --probe output: each instance's supply collapse (V) over one clock cycle.
VFIT.json   per cell type (Vt, a) of delay ~ V / (V - Vt)^a, fitted to the ff_n40C 1.98/3.60/5.50 V libs.

Every cell arc on the launch clock branch, the data path and the capture clock branch is
re-timed at its supply during its switching interval: delay * f(Vnom - max collapse over
[input arrival, output arrival]). Wires and the capture flop's hold time are left as they
are. Launch-side slowdown adds to hold slack and capture-side slowdown takes from it, so a
droop shared by both branches cancels; what costs margin is the difference.
Paths on a clock asynchronous to the main one (jtag_tck) are evaluated at every phase of
the droop waveform and the worst kept.
"""
import argparse, json, numpy as np
ap = argparse.ArgumentParser()
ap.add_argument("hold"); ap.add_argument("probe"); ap.add_argument("vfit")
ap.add_argument("--vnom", type=float, default=3.6)
ap.add_argument("--sweep-async-clocks", default="jtag_tck")
ap.add_argument("--scale", type=float, default=1.0, help="scale the droop (the solve is linear in current)")
ap.add_argument("--top", type=int, default=12)
a = ap.parse_args()
P = np.load(a.probe); names = list(P["names"]); W = P["wave"].astype(float) * a.scale; DT = float(P["dt"])
NB = W.shape[1]; T = NB * DT
row = {n: i for i, n in enumerate(names)}
fit = json.load(open(a.vfit))
def factor(cell, v):
    vt, al = fit.get(cell, (1.08, 1.23))                  # median fit if a cell is missing
    return (v / (v - vt) ** al) / (a.vnom / (a.vnom - vt) ** al)
miss = set()
def stages(points):
    """(instance, cell, t_in, t_out) for each input->output arc, times in ns"""
    out = []; prev = None
    for p in points or []:
        if prev and p["instance"] and p["instance"] == prev["instance"] and p["arrival"] >= prev["arrival"]:
            out.append((p["instance"], p["cell"], prev["arrival"] * 1e9, p["arrival"] * 1e9))
        prev = p
    return out
def delta(st, shift):
    d = 0.0
    for inst, cell, t0, t1 in st:
        i = row.get(inst)
        if i is None: miss.add(inst); continue
        b0 = int(np.floor(((t0 + shift) % T) / DT)); b1 = int(np.ceil(((t1 + shift) % T) / DT))
        idx = np.arange(b0, b1 + 1 if b1 >= b0 else b1 + NB + 1) % NB
        drop = W[i, idx].max()
        d += (t1 - t0) * (factor(cell, a.vnom - drop) - 1.0)
    return d
res = []
for c in json.load(open(a.hold))["checks"]:
    sc, dp, tc = stages(c.get("source_clock_path")), stages(c.get("source_path")), stages(c.get("target_clock_path"))
    shifts = np.arange(0, T, 0.5) if c.get("source_clock") in a.sweep_async_clocks.split(",") else [0.0]
    worst = None
    for s in shifts:
        dl, dd, dc = delta(sc, s), delta(dp, s), delta(tc, s)
        ds = dl + dd - dc
        if worst is None or ds < worst[0]: worst = (ds, dl, dd, dc, s)
    s0 = c["slack"] * 1e9
    res.append((s0 + worst[0], s0, *worst, c["path_group"], c["startpoint"], c["endpoint"]))
res.sort()
neg = [r for r in res if r[0] < 0]
print(f"{len(res)} hold paths (min_ff, slack < 1 ns), droop x{a.scale}; probe misses {len(miss)} instances")
print(f"worst hold slack: {res[0][0]:+.3f} ns (sign-off {res[0][1]:+.3f}); violators {len(neg)}")
d = np.array([r[2] for r in res]); print(f"slack change: min {d.min():+.3f} ns, median {np.median(d):+.3f}, max {d.max():+.3f}")
print(f"{'slack':>7} {'signoff':>7} {'change':>7} {'launch':>7} {'data':>7} {'capture':>7}  group  endpoint")
for r in res[:a.top]:
    print(f"{r[0]:+7.3f} {r[1]:+7.3f} {r[2]:+7.3f} {r[3]:+7.3f} {r[4]:+7.3f} {r[5]:+7.3f}  {r[7]:<5.5s} {r[9][-60:]}")
d2 = sorted(res, key=lambda r: r[2])[:5]
print("largest losses:")
for r in d2: print(f"   {r[2]:+.3f} ns (slack {r[1]:+.3f} -> {r[0]:+.3f})  {r[7]}  {r[8][-45:]} -> {r[9][-45:]}")
