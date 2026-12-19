"""Upper bound on the current in every Metal1 rail, from the rail's own geometry.

    em_rail_bound.py DIR NET [em_psm_check.py options]   (e.g. --scale 1.0 --pad ...)

A rail here is one Metal1 rectangle of NET in DIR/shapes.csv (the physical
metal, not a y coordinate). Every PDNSim node inside it belongs to it. On that
rail:

  taps   nodes with a branch to another layer (Via1) or to a pin that is not a
         standard-cell pin (a macro). The rest of the network can push or pull
         current only through these. Metal1 nodes PDNSim puts on cells' own
         metal within 1.3 um of the rail's centre line count as the rail.
  loads  standard-cell pins (em_sp_pin1.py's rule: all links on Metal1, inside
         one rail). In silicon a cell's supply pin is the rail's own metal, so
         its load is drawn from the rail where its links land.

Between two neighbouring taps a and b the rail is a 1-D resistor of
R = rho_sq * L / w with sinks i_k. The current at any point of it is
(V_a - V_b) / R + sum_k i_k * (R_kb / R) - sum_{k left of the point} i_k, so

        |I| <= |V_a - V_b| / R  +  sum_k i_k

whatever the rest of the grid does: the first term is the through-current the
grid drives along the rail between unequal taps, the second the span's own
load. A load whose links reach both sides of a tap is counted in every span it
touches. Rail ends beyond the last tap carry at most their own load.

V comes from the same solve em_psm_check.py does (patches and pad model, every
pad mode it is given; the worst is reported), on whichever netlist DIR holds.
That network decides the tap voltages, nothing else: the bound does not use the
solve's rail or pin-link currents. The tap voltages hardly depend on the
pin model, so the bound is also a check on em_sp_pin1.py.

The bound fails (exit 1) when any rail exceeds the limit, and refuses to
report (exit 2) when any load, tap or pin cannot be placed on a rail.
"""
import sys, re, collections, bisect
D, NET = sys.argv[1], sys.argv[2]
src = open(__file__.replace("em_rail_bound.py", "em_psm_check.py")).read()
src = src[:src.index("rows, uncovered, fails =")]
# keep the node voltages of each solve
src = src.replace("    cur = (v[a] - v[b]) * g * 1e3\n",
                  "    cur = (v[a] - v[b]) * g * 1e3\n    solve.V = {k: v[i] for k, i in idx.items()}\n", 1)
assert "solve.V" in src, "em_psm_check.py changed: cannot capture node voltages"
sys.argv = [sys.argv[0], D] + sys.argv[3:]
exec(compile(src, "em_psm_check.py", "exec"))

import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from em_rails import Rails, cell_pin_rail, g
RL = Rails(f"{D}/shapes.csv", NET, DBU)
rails = RL.r
rail_of = RL.of

# netlist: resistors and loads (scaled like the checker does)
R, I = [], collections.Counter()
for line in open(f"{D}/{NET}.sp"):
    t = line.split()
    if not t: continue
    if t[0][0] == "R": R.append((t[1], t[2], float(t[3].split("=")[1])))
    elif t[0][0] == "I": I[t[1]] += float(t[4]) * 1e3 * SCALE

nbr = collections.defaultdict(list)
for a, b, r in R: nbr[a].append(b); nbr[b].append(a)
# standard-cell pins, by em_sp_pin1.py's rule (em_rails.cell_pin_rail)
cellpin = {}
for n in nbr:
    gn = g(n)
    if not gn or gn[0] != "ITermNode": continue
    r_ = cell_pin_rail(RL, [g(m) for m in nbr[n]])
    if r_ is not None: cellpin[n] = (r_, [g(m) for m in nbr[n]])
unplaced = collections.Counter()
node_rail = {}; offrail = set()
for n in nbr:
    gn = g(n)
    if gn and gn[0] == "Node" and gn[1] == "Metal1":
        r_ = rail_of(gn[2], gn[3])
        if r_ is None: offrail.add(n)        # macro or other Metal1, not a rail
        else: node_rail[n] = r_

LIM = J["Metal1"]
worst_all = []
modes = PAD_MODES
for mode in modes:
    solve(f"{D}/{NET}.sp", NET, mode)
    V = solve.V
    taps = collections.defaultdict(dict)     # rail -> {x: V}
    loads = collections.defaultdict(list)    # rail -> [(xmin, xmax, mA)]
    for n, r_ in node_rail.items():
        gn = g(n)
        for m in nbr[n]:
            if m in cellpin: continue
            gm = g(m)
            if gm and gm[0] == "Node" and gm[1] == "Metal1" and m in node_rail:
                if node_rail[m] == r_: continue
                unplaced["Metal1 branch between two rails"] += 1; continue
            taps[r_][gn[2]] = V[n] * 1e3      # mV: a Via1 or a macro pin
            break
    for p, (r_, ls) in cellpin.items():
        if p not in I: continue
        xs = [q[2] for q in ls]
        loads[r_].append((min(xs), max(xs), I[p]))
    covered = sum(i for v in loads.values() for _, _, i in v)
    allload = sum(I[p] for p in cellpin if p in I)
    if abs(covered - allload) > 1e-9: unplaced["cell-pin load not on a rail (mA)"] = allload - covered
    other = sum(I.values()) - allload
    w_all = []
    for r_, bx in enumerate(rails):
        w = bx[3] - bx[1]; lim = LIM * w
        xs = sorted(taps.get(r_, {}))
        ls = loads.get(r_, [])
        if not xs:
            if ls: unplaced["rail with loads and no tap"] += 1
            continue
        edges = [bx[0]] + xs + [bx[2]]
        for k in range(len(edges) - 1):
            x0, x1 = edges[k], edges[k + 1]
            span_load = sum(i for a, b, i in ls if b >= x0 - 1e-6 and a <= x1 + 1e-6)
            if 0 < k < len(edges) - 2:
                Rs = RSQ["Metal1"] * (x1 - x0) / w
                thru = abs(taps[r_][x0] - taps[r_][x1]) * 1e-3 / Rs * 1e3 if Rs > 0 else 0.0
            else:
                thru = 0.0               # a rail end past its last tap: no second source
            b_ = thru + span_load
            w_all.append((b_ / lim, b_, thru, span_load, bx[1], x0, x1, lim, mode))
    w_all.sort(reverse=True)
    print(f"{NET} [pad {mode}]: {len(offrail)} Metal1 nodes off every rail (macro metal; links to them are taps); {len(rails)} Metal1 rail shapes, {sum(1 for r_ in taps if taps[r_])} with taps; "
          f"cell-pin load {allload:.3f} mA ({covered:.3f} mA placed on rails), other loads (macros) {other:.3f} mA")
    for q in w_all[:5]:
        print(f"   bound {q[0]:.2f}x = {q[1]:.3f} mA (through {q[2]:.3f} + span load {q[3]:.3f}) "
              f"rail y {q[4]:.2f}, taps x {q[5]:.2f}..{q[6]:.2f}  (lim {q[7]:.2f} mA)")
    worst_all += w_all[:1]
if unplaced:
    print("ERROR: could not place:", dict(unplaced)); sys.exit(2)
worst = max(worst_all)
print(f"{NET}: worst Metal1 rail bound {worst[0]:.2f}x (pad {worst[8]})")
sys.exit(1 if worst[0] > 1.0 else 0)
