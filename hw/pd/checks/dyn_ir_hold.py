"""Lower bound on hold slack under dynamic supply droop, per path.

    dyn_ir_hold.py HOLD.json PROBE.npz VFIT.json --sram-trace TRACE.csv
                   [--scale K] [--vnom 3.6] [--sweep-async-clocks jtag_tck] [--allow-uncovered]

HOLD.json   OpenSTA `report_checks -path_delay min -format json` (min_ff), sign-off derate included.
PROBE.npz   dyn_ir.py --probe output: each instance's supply collapse (V) over one clock cycle.
VFIT.json   dyn_ir_fit.py output: per cell type (Vt, a) of delay ~ V / (V - Vt)^a, and the
            hold/removal tables of every sequential cell (ff_n40C 1.98/3.60/5.50 V) and of the
            SRAM macro (ff_n40C 1.98/3.60 V).
TRACE.csv   dyn_ir.py --out trace of the same run: its sram_collapse_V column is the worst
            SRAM pin-pair collapse at each time, used for endpoints on a macro (the probe has
            no macro rows).

The result is a bound, not an estimate. Droop slows cells. On the launch clock branch and the
data path that helps hold; on the capture clock branch and in the capture cell's own hold
time it costs. So:

  launch / data arcs   credited with the LEAST slowdown: the smallest collapse the cell sees
                       anywhere in its window. An instance the probe does not cover gets none.
  capture arcs         charged the MOST slowdown: the largest collapse in the window. An
                       instance the probe does not cover is charged the largest collapse of
                       any probed instance at any time.
  window               an arc's STA interval [input arrival, output arrival], extended by the
                       largest delay the droop can have added upstream of it, so a cell that
                       switches later than STA says is still looked at when it switches.
  common clock path    cells on both the launch and the capture clock branch see one supply
                       and one edge, so their slowdown cancels exactly and is left out of
                       both sums (it still extends the windows downstream).
  capture hold time    read from the tables at the path's slews and at the lowest supply
                       within --hold-window of the (possibly delayed) capture edge: quadratic
                       through three voltages for standard cells, the chord between 1.98 and
                       3.60 V for the SRAM (hold time is convex in supply over that range, so
                       the chord is at or above the true value).

Paths on a clock asynchronous to the main one (jtag_tck) are evaluated at every phase of the
droop waveform and the worst kept. Wires are unchanged.

Exit status is 1 if any path's bound is negative, if any supply falls below 1.98 V (the
lowest characterised library, so no bound exists), if a number is not finite, or, without
--allow-uncovered, if a capture-side arc or an endpoint had to use a fallback. It is 0 only
when every path has a non-negative bound from characterised data.
"""
import argparse, json, sys
import numpy as np
ap = argparse.ArgumentParser()
ap.add_argument("hold"); ap.add_argument("probe"); ap.add_argument("vfit")
ap.add_argument("--vnom", type=float, default=3.6)
ap.add_argument("--vmin", type=float, default=1.98, help="lowest characterised supply (V)")
ap.add_argument("--sweep-async-clocks", default="jtag_tck")
ap.add_argument("--scale", type=float, default=1.0, help="scale the droop (the solve is linear in current)")
ap.add_argument("--top", type=int, default=12)
ap.add_argument("--hold-window", type=float, default=1.0, help="ns either side of the capture edge")
ap.add_argument("--sram-trace", default=None,
                help="dyn_ir.py trace CSV of the same run: collapse at macro endpoints (column sram_collapse_V)")
ap.add_argument("--allow-uncovered", action="store_true",
                help="do not fail when a capture-side arc or an endpoint used a fallback (still reported)")
a = ap.parse_args()
P = np.load(a.probe); names = list(P["names"]); W = P["wave"].astype(float) * a.scale; DT = float(P["dt"])
NB = W.shape[1]; T = NB * DT
row = {n: i for i, n in enumerate(names)}
WMAX = float(W.max())                                   # worst collapse of any probed instance, any time
SR = None
if a.sram_trace:
    tr = np.genfromtxt(a.sram_trace, delimiter=",", names=True)
    SR = np.asarray(tr["sram_collapse_V"], float) * a.scale
    if len(SR) != NB: raise SystemExit(f"ERROR: {a.sram_trace} has {len(SR)} steps, the probe {NB}")
VF = json.load(open(a.vfit))
fit = VF["delay"] if "delay" in VF else VF
HOLD = VF.get("hold")
if HOLD is None: raise SystemExit("VFIT.json has no hold tables: regenerate it with dyn_ir_fit.py")
VOLT = {"1v98": 1.98, "3v60": 3.60, "5v50": 5.50}
low_v = set()                                           # (what, instance) whose supply fell below --vmin
def factor(cell, v):
    vt, al = fit.get(cell, (1.08, 1.23))                # median fit if a cell is missing
    v = max(v, a.vmin)                                  # below vmin there is no model: flagged by the caller
    return (v / (v - vt) ** al) / (a.vnom / (a.vnom - vt) ** al)
def stages(points):
    """(instance, cell, t_in, t_out) for each input->output arc, times in ns"""
    out = []; prev = None
    for p in points or []:
        if prev and p["instance"] and p["instance"] == prev["instance"] and p["arrival"] >= prev["arrival"]:
            out.append((p["instance"], p["cell"], prev["arrival"] * 1e9, p["arrival"] * 1e9))
        prev = p
    return out
def bins(t0, t1, shift):
    if t1 - t0 >= T: return np.arange(NB)
    b0 = int(np.floor(((t0 + shift) % T) / DT)); n = int(np.ceil((t1 - t0) / DT)) + 1
    return np.arange(b0, b0 + min(n, NB)) % NB
def bound(st, shift, cum=0.0, common=frozenset()):
    """(least slowdown, most slowdown, upstream most-slowdown after the last arc) in ns"""
    lo = hi = 0.0
    for inst, cell, t0, t1 in st:
        i = row.get(inst)
        if i is None:
            dmin, dmax = 0.0, WMAX
        else:
            w = W[i, bins(t0, t1 + cum, shift)]; dmin, dmax = float(w.min()), float(w.max())
        if a.vnom - dmax < a.vmin: low_v.add(("arc", inst))
        slo = (t1 - t0) * (factor(cell, a.vnom - dmin) - 1.0)
        shi = (t1 - t0) * (factor(cell, a.vnom - dmax) - 1.0)
        if inst not in common:
            lo += slo; hi += shi
        cum += shi
    return lo, hi, cum
def bilin(t, s1, s2):
    x1, x2, tb = (np.array(q) for q in t)
    col = np.array([np.interp(s2, x2, tb[k]) for k in range(len(x1))])
    return float(np.interp(s1, x1, col))   # clamps at the table edge
ep_fallback = set()
def hold_change(c, shift, cum):
    """Largest increase (ns) of the capture cell's hold/removal time over the capture window."""
    ep = (c.get("source_path") or [{}])[-1]; ck = (c.get("target_clock_path") or [{}])[-1]
    inst, cell, pin = ep.get("instance"), ep.get("cell"), (ep.get("pin") or "").rsplit("/", 1)[-1].split("[")[0]
    arcs = HOLD.get(cell, {}).get(pin)
    t = ck["arrival"] * 1e9
    idx = bins(t - a.hold_window, t + a.hold_window + cum, shift)
    if inst in row: drop = float(W[row[inst], idx].max())
    elif SR is not None: drop = float(SR[idx].max())
    else:
        ep_fallback.add(f"{cell}/{pin}: no probe row and no --sram-trace"); drop = WMAX
    v = a.vnom - drop
    if v < a.vmin: low_v.add(("endpoint", inst)); v = a.vmin
    if not arcs:
        ep_fallback.add(f"{cell}/{pin}: no hold tables")
        return max(0.0, c["margin"] * 1e9 * (factor("", v) - 1.0)), drop
    ds, cs = (ep.get("slew") or 0) * 1e9, (ck.get("slew") or 0) * 1e9
    worst = 0.0
    for arc in arcs.values():
        vs = sorted(arc, key=VOLT.get); x = np.array([VOLT[k] for k in vs])
        m = [bilin(arc[k], ds, cs) for k in vs]
        q = np.polyfit(x, m, 2 if len(vs) == 3 else 1)   # two voltages (SRAM): the chord
        worst = max(worst, float(np.polyval(q, v) - np.polyval(q, a.vnom)))
    return worst, drop
res = []; common_n = 0
for c in json.load(open(a.hold))["checks"]:
    sc, dp, tc = stages(c.get("source_clock_path")), stages(c.get("source_path")), stages(c.get("target_clock_path"))
    same = c.get("source_clock") == c.get("target_clock") and c.get("source_clock_edge") == c.get("target_clock_edge")
    common = frozenset(x[0] for x in sc) & frozenset(x[0] for x in tc) if same else frozenset()
    common_n += len(common)
    shifts = np.arange(0, T, 0.5) if c.get("source_clock") in a.sweep_async_clocks.split(",") else [0.0]
    worst = None
    for s in shifts:
        l_lo, _, cum = bound(sc, s, 0.0, common)
        d_lo, _, _ = bound(dp, s, cum)
        _, c_hi, ccum = bound(tc, s, 0.0, common)
        dh, _ = hold_change(c, s, ccum)
        ds = l_lo + d_lo - c_hi - dh
        if worst is None or ds < worst[0]: worst = (ds, l_lo, d_lo, c_hi, s, dh)
    s0 = c["slack"] * 1e9
    res.append((s0 + worst[0], s0, *worst[:5], c["path_group"], c["startpoint"], c["endpoint"], worst[5]))
# which uncovered instances are on a capture branch (charged WMAX) and which only on a launch/data one (no credit)
cap_inst = set(); help_inst = set()
for c in json.load(open(a.hold))["checks"]:
    for x in stages(c.get("target_clock_path")):
        if x[0] not in row: cap_inst.add(x[0])
    for k in ("source_clock_path", "source_path"):
        for x in stages(c.get(k)):
            if x[0] not in row: help_inst.add(x[0])
res.sort()
neg = [r for r in res if r[0] < 0]
bad = [r for r in res if not np.isfinite(r[0])]
print(f"{len(res)} hold paths (min_ff, slack < 1 ns), droop x{a.scale}: lower bound on slack")
print(f"coverage: capture-branch instances without a probe row {len(cap_inst)} (charged the worst collapse, "
      f"{WMAX*1e3:.0f} mV); launch/data instances without one {len(help_inst - cap_inst)} (no credit); "
      f"endpoint fallbacks {len(ep_fallback)} {sorted(ep_fallback)[:4]}")
print(f"supply below {a.vmin} V (no characterised model): {len(low_v)} "
      f"{sorted(x[1][-40:] for x in low_v)[:3]}")
dh = np.array([r[10] for r in res]); print(f"capture hold-time increase: max {dh.max()*1e3:.0f} ps, median {np.median(dh)*1e3:.0f} ps")
print(f"worst hold slack: {res[0][0]:+.3f} ns (sign-off {res[0][1]:+.3f}); violators {len(neg)}")
d = np.array([r[2] for r in res]); print(f"slack change: min {d.min():+.3f} ns, median {np.median(d):+.3f}, max {d.max():+.3f}")
print(f"{'slack':>7} {'signoff':>7} {'change':>7} {'launch':>7} {'data':>7} {'capture':>7} {'hold+':>6}  group  endpoint")
for r in res[:a.top]:
    print(f"{r[0]:+7.3f} {r[1]:+7.3f} {r[2]:+7.3f} {r[3]:+7.3f} {r[4]:+7.3f} {r[5]:+7.3f} {r[10]:+6.3f}  {r[7]:<5.5s} {r[9][-60:]}")
px = [r for r in res if "sram" in r[9]]
if px:
    r = px[0]
    print(f"worst SRAM-pin endpoint: {r[0]:+.3f} ns (sign-off {r[1]:+.3f}, hold +{r[10]*1e3:.0f} ps)  {r[9][-50:]}")
d2 = sorted(res, key=lambda r: r[2])[:5]
print("largest losses:")
for r in d2: print(f"   {r[2]:+.3f} ns (slack {r[1]:+.3f} -> {r[0]:+.3f})  {r[7]}  {r[8][-45:]} -> {r[9][-45:]}")
why = []
if neg: why.append(f"{len(neg)} paths with a negative bound")
if bad: why.append(f"{len(bad)} non-finite results")
if low_v: why.append(f"{len(low_v)} supplies below {a.vmin} V")
if (cap_inst or ep_fallback) and not a.allow_uncovered:
    why.append(f"{len(cap_inst)} uncovered capture instances, {len(ep_fallback)} endpoint fallbacks")
if why:
    print("RESULT: FAIL: " + "; ".join(why)); sys.exit(1)
print("RESULT: PASS: every path has a non-negative bound from characterised data")
