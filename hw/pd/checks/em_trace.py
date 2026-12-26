"""Trace where the current in one PDN branch comes from and goes to.

em_trace.py OUTDIR NET X Y LAYER [em_psm_check.py options]
Solves NET the way em_psm_check.py does (same patches, pad model; ring mode),
finds the LAYER branch nearest (X, Y) um, then prints
  - the Metal1 rail current profile and the Via1 currents on that rail,
  - the downstream path: from the branch, follow the largest outgoing current
    until it reaches a load,
  - the upstream path: follow the largest incoming current back to a source,
  - which loads that branch's current ends in (proportional flow split).
"""
import sys, collections, heapq
D, NET, X0, Y0, LAY = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4]), sys.argv[5]
src = open(__file__.replace("em_trace.py", "em_psm_check.py")).read()
src = src[:src.index("rows, uncovered, fails =")]
sys.argv = [sys.argv[0], D] + sys.argv[6:]
exec(compile(src, "em_psm_check.py", "exec"))
mode = "ring" if "ring" in PAD_MODES else PAD_MODES[0]
br, load, tot = solve(f"{D}/{NET}.sp", NET, mode)
# em_psm_check.py applies SCALE when it reports, not in solve(): do the same
# here so every current printed below is on the checker's scale.
br = [(a, b, c * SCALE, o) for a, b, c, o in br]; load *= SCALE
loads = collections.Counter()
for line in open(f"{D}/{NET}.sp"):
    t = line.split()
    if t and t[0][0] == "I": loads[t[1]] += float(t[4]) * 1e3 * SCALE
print(f"currents scaled by {SCALE} (as em_psm_check.py reports them)")
out = collections.defaultdict(list); inn = collections.defaultdict(list)
for n1, n2, c, ohm in br:
    if c < 0: n1, n2, c = n2, n1, -c
    if c < 1e-6: continue
    out[n1].append((c, n2)); inn[n2].append((c, n1))
def g(n):
    r = geo(n)
    if r: return r
    m = NODE.match(n)
    if m: return ("pin " + m.group(1), int(m.group(2)) / DBU, int(m.group(3)) / DBU)
    return ("pad model", float("nan"), float("nan"))
def fmt(n):
    l, x, y = g(n); return f"{l} ({x:.2f},{y:.2f})"
best = None
for n1, n2, c, ohm in br:
    a, b = g(n1), g(n2)
    if a[0] != LAY or b[0] != LAY: continue
    d = min(abs(a[1] - X0) + abs(a[2] - Y0), abs(b[1] - X0) + abs(b[2] - Y0))
    if best is None or d < best[0]: best = (d, n1, n2, c)
_, n1, n2, c = best
if c < 0: n1, n2, c = n2, n1, -c
print(f"{NET} total load {abs(load):.3f} mA; branch {fmt(n1)} -> {fmt(n2)} carries {c:.3f} mA")
yr = g(n1)[2]
# rail profile
rail = sorted((min(g(a)[1], g(b)[1]), max(g(a)[1], g(b)[1]), cc if g(a)[1] < g(b)[1] else -cc)
              for a, b, cc, _ in br if g(a)[0] == g(b)[0] == "Metal1" and abs(g(a)[2] - yr) < 0.05 and abs(g(b)[2] - yr) < 0.05)
print(f"Metal1 rail y {yr:.2f}: current along x (+ = flowing east), every ~10 um:")
last = -99
for x1, x2, cc in rail:
    if x1 - last >= 10 or abs(cc) > 0.3: print(f"   x {x1:8.2f}-{x2:8.2f}  {cc:+.3f} mA"); last = x1
vias = sorted((g(a)[1], (cc if g(a)[0] == "Metal1" else -cc)) for a, b, cc, _ in br
              if {g(a)[0], g(b)[0]} == {"Metal1", "Metal2"} and abs(g(a)[2] - yr) < 0.5 and abs(cc) > 0.005)
print("Via1 on that rail (+ = current going UP out of the rail, - = feeding the rail):")
for x, cc in vias: print(f"   x {x:8.2f}  {cc:+.3f} mA")
cells = sum(v for k, v in loads.items() if abs(g(k)[2] - yr) < 4.0 and X0 - 100 < g(k)[1] < X0 + 100)
print(f"cell loads within 4 um of the rail, x +/-100 um: {cells:.3f} mA")
def walk(n, nxt, steps=400):
    path = [n]; seen = {n}
    for _ in range(steps):
        cand = [x for x in nxt[path[-1]] if x[1] not in seen]
        if not cand: break
        cc, m = max(cand); path.append(m); seen.add(m)
        if nxt is out and loads.get(m, 0) > 0 and not out[m]: break
    return path
def summarise(path, nxt):
    segs = []; prev = None
    for i in range(1, len(path)):
        a, b = path[i - 1], path[i]
        cc = max(x for x in nxt[a] if x[1] == b)[0] if nxt is out else max(x for x in inn[a] if x[1] == b)[0]
        lay = g(a)[0] if g(a)[0] == g(b)[0] else f"{g(a)[0]}->{g(b)[0]}"
        if prev and prev[0] == lay and lay.startswith("Metal") and "->" not in lay:
            prev[2] = b; prev[3] = max(prev[3], cc)
        else:
            prev = [lay, a, b, cc]; segs.append(prev)
    for lay, a, b, cc in segs: print(f"   {lay:16s} {fmt(a)} .. {fmt(b)}   up to {cc:.3f} mA")

# Proportional split of the branch current into loads downstream.
share = collections.Counter({n2: c}); sink = collections.Counter()
order = []; q = [n2]; indeg = collections.Counter()
# topological order of the DAG reachable from n2 (current flows downhill in voltage, so it is acyclic)
reach = set(); st = [n2]
while st:
    u = st.pop()
    if u in reach: continue
    reach.add(u); st += [m for _, m in out[u]]
for u in reach:
    for _, m in out[u]:
        if m in reach: indeg[m] += 1
q = [u for u in reach if indeg[u] == 0]
while q:
    u = q.pop(); order.append(u)
    for _, m in out[u]:
        if m in reach:
            indeg[m] -= 1
            if indeg[m] == 0: q.append(m)
for u in order:
    f = share[u]
    if f <= 0: continue
    tout = sum(cc for cc, _ in out[u]); l = loads.get(u, 0)
    tot_ = tout + l
    if l: sink[u] += f * l / tot_
    for cc, m in out[u]: share[m] += f * cc / tot_
by = collections.Counter()
for k, v in sink.items():
    l, x, y = g(k)
    if x != x: continue
    by[(round(x / 50) * 50, round(y / 50) * 50)] += v
print(f"where the {c:.3f} mA ends up (loads, 50 um bins, top 12; {sum(sink.values()):.3f} mA traced):")
for (x, y), v in by.most_common(12): print(f"   near ({x:4d},{y:4d})  {v:.3f} mA")
big = sorted(((v, k) for k, v in sink.items()), reverse=True)[:6]
for v, k in big: print(f"   single load {fmt(k)}: {v:.3f} mA of the branch (node load {loads[k]:.3f} mA)")
# Nodes on the rail where current leaves it other than into the rail itself.
if len(sys.argv) > 2 or True:
    import math
    nb = collections.defaultdict(list)
    for a, b, cc, ohm in br:
        nb[a].append((b, cc, ohm)); nb[b].append((a, -cc, ohm))
    print("rail nodes in x +/-120 um whose current leaves the rail (>0.05 mA) through a non-rail neighbour:")
    for n, lst in nb.items():
        l, x, y = g(n)
        if l != "Metal1" or abs(y - yr) > 0.05 or abs(x - X0) > 120: continue
        for m, cc, ohm in lst:
            lm, xm, ym = g(m)
            if lm == "Metal1" and abs(ym - yr) < 0.05: continue
            if abs(cc) > 0.05:
                print(f"   ({x:.2f},{y:.2f}) -> {lm} ({xm:.2f},{ym:.2f}) {cc:+.3f} mA, R {ohm:.4g}")
                # one more hop from that neighbour
                for m2, c2, o2 in nb[m]:
                    if m2 == n or abs(c2) < 0.05: continue
                    l2, x2, y2 = g(m2); print(f"        then -> {l2} ({x2:.2f},{y2:.2f}) {c2:+.3f} mA, R {o2:.4g}")
