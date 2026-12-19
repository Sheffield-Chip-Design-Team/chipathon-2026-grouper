"""Hold slack under dynamic supply droop, per path.

    dyn_ir_hold.py HOLD.json PROBE.npz VFIT.json [--vnom 3.6] [--sweep-async-clocks jtag_tck]

HOLD.json   OpenSTA `report_checks -path_delay min -format json` (min_ff), sign-off derate included.
PROBE.npz   dyn_ir.py --probe output: each instance's supply collapse (V) over one clock cycle.
VFIT.json   dyn_ir_fit.py output: per cell type (Vt, a) of delay ~ V / (V - Vt)^a, and every
            sequential cell's hold/removal tables, from the ff_n40C 1.98/3.60/5.50 V libs.

Every cell arc on the launch clock branch, the data path and the capture clock branch is
re-timed at its supply during its switching interval: delay * f(Vnom - max collapse over
[input arrival, output arrival]). Launch-side slowdown adds to hold slack and capture-side
slowdown takes from it, so a droop shared by both branches cancels; what costs margin is the
difference. The capture flop's own hold (or removal) time is re-read from its tables at the
path's data and clock slews and at the flop's supply around the capture edge (the worst
collapse within --hold-window ns of it), interpolated quadratically through the three
libraries; any increase over the 3.6 V value is taken from the slack. Wires are unchanged.
Endpoints whose cell has no tables at other supplies (the SRAM macros' CEN/WEN/D) get a
proxy instead: their hold requirement scaled by the median standard cell's delay factor.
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
ap.add_argument("--hold-window", type=float, default=1.0, help="ns either side of the capture edge")
ap.add_argument("--unprobed-drop", type=float, default=0.532,
                help="V of collapse assumed (times --scale) at an endpoint the probe does not cover, such as an "
                     "SRAM macro; default: the worst SRAM pin-pair collapse in the signoff7 stress case")
a = ap.parse_args()
P = np.load(a.probe); names = list(P["names"]); W = P["wave"].astype(float) * a.scale; DT = float(P["dt"])
NB = W.shape[1]; T = NB * DT
row = {n: i for i, n in enumerate(names)}
VF = json.load(open(a.vfit))
fit = VF["delay"] if "delay" in VF else VF
HOLD = VF.get("hold")
if HOLD is None: raise SystemExit("VFIT.json has no hold tables: regenerate it with dyn_ir_fit.py")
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
VL = np.array([1.98, 3.60, 5.50])
def bilin(t, s1, s2):
    x1, x2, tb = (np.array(q) for q in t)
    col = np.array([np.interp(s2, x2, tb[k]) for k in range(len(x1))])
    return float(np.interp(s1, x1, col))   # clamps at the table edge
nohold = set()
def hold_change(c, shift):
    """Increase (ns) of the capture flop's hold/removal time at its drooped supply."""
    ep = (c.get("source_path") or [{}])[-1]; ck = (c.get("target_clock_path") or [{}])[-1]
    inst, cell, pin = ep.get("instance"), ep.get("cell"), (ep.get("pin") or "").rsplit("/", 1)[-1]
    arcs = HOLD.get(cell, {}).get(pin)
    t = ck["arrival"] * 1e9
    if inst not in row:
        drop = a.unprobed_drop * a.scale; v = a.vnom - drop
        nohold.add(f"{cell}/{pin}")
        return max(0.0, c["margin"] * 1e9 * (factor("", v) - 1.0)), drop
    b0 = int(np.floor(((t - a.hold_window + shift) % T) / DT)); b1 = int(np.ceil(((t + a.hold_window + shift) % T) / DT))
    idx = np.arange(b0, b1 + 1 if b1 >= b0 else b1 + NB + 1) % NB
    drop = W[row[inst], idx].max(); v = a.vnom - drop
    if not arcs:
        # No tables at other supplies (the SRAM macro has one lib per corner). Proxy, not
        # characterised: scale the path's hold requirement like a median standard cell.
        nohold.add(f"{cell}/{pin}")
        return max(0.0, c["margin"] * 1e9 * (factor("", v) - 1.0)), drop
    ds, cs = (ep.get("slew") or 0) * 1e9, (ck.get("slew") or 0) * 1e9
    worst = 0.0
    for arc in arcs.values():
        m = [bilin(arc[k], ds, cs) for k in ("1v98", "3v60", "5v50")]
        q = np.polyfit(VL, m, 2)
        worst = max(worst, float(np.polyval(q, v) - np.polyval(q, a.vnom)))
    return worst, drop
res = []
for c in json.load(open(a.hold))["checks"]:
    sc, dp, tc = stages(c.get("source_clock_path")), stages(c.get("source_path")), stages(c.get("target_clock_path"))
    shifts = np.arange(0, T, 0.5) if c.get("source_clock") in a.sweep_async_clocks.split(",") else [0.0]
    worst = None
    for s in shifts:
        dl, dd, dc = delta(sc, s), delta(dp, s), delta(tc, s)
        dh, _ = hold_change(c, s)
        ds = dl + dd - dc - dh
        if worst is None or ds < worst[0]: worst = (ds, dl, dd, dc, s, dh)
    s0 = c["slack"] * 1e9
    res.append((s0 + worst[0], s0, *worst[:5], c["path_group"], c["startpoint"], c["endpoint"], worst[5]))
res.sort()
neg = [r for r in res if r[0] < 0]
print(f"{len(res)} hold paths (min_ff, slack < 1 ns), droop x{a.scale}; probe misses {len(miss)} instances; "
      f"{len(nohold)} endpoint pin types without tables, hold scaled by the median-cell proxy: {sorted({n.split('/')[0].split('__')[-1] for n in nohold})}")
dh = np.array([r[10] for r in res]); print(f"capture hold-time increase: max {dh.max()*1e3:.0f} ps, median {np.median(dh)*1e3:.0f} ps")
print(f"worst hold slack: {res[0][0]:+.3f} ns (sign-off {res[0][1]:+.3f}); violators {len(neg)}")
d = np.array([r[2] for r in res]); print(f"slack change: min {d.min():+.3f} ns, median {np.median(d):+.3f}, max {d.max():+.3f}")
print(f"{'slack':>7} {'signoff':>7} {'change':>7} {'launch':>7} {'data':>7} {'capture':>7} {'hold+':>6}  group  endpoint")
for r in res[:a.top]:
    print(f"{r[0]:+7.3f} {r[1]:+7.3f} {r[2]:+7.3f} {r[3]:+7.3f} {r[4]:+7.3f} {r[5]:+7.3f} {r[10]:+6.3f}  {r[7]:<5.5s} {r[9][-60:]}")
px = [r for r in res if "sram" in r[9]]
if px:
    r = px[0]
    print(f"worst SRAM-pin endpoint (proxy hold scaling, not characterised): {r[0]:+.3f} ns "
          f"(sign-off {r[1]:+.3f}, hold +{r[10]*1e3:.0f} ps)  {r[9][-50:]}")
d2 = sorted(res, key=lambda r: r[2])[:5]
print("largest losses:")
for r in d2: print(f"   {r[2]:+.3f} ns (slack {r[1]:+.3f} -> {r[0]:+.3f})  {r[7]}  {r[8][-45:]} -> {r[9][-45:]}")
