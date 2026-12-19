"""Rewrite a PDNSim netlist so a macro's supply pin no longer acts as a
zero-resistance star.

PDNSim ties a macro's pin (one ITermNode) to every grid node over the macro's
pin metal with 1 mOhm: for the SRAMs, 236-371 nodes across 300 x 515 um. That
makes the whole macro an ideal conductor the grid can route current through.
Here each such pin's links are removed and its load is split equally over the
nodes it was tied to that reach the grid without the star (pin metal that only
the star connected is dropped), so the grid delivers every share locally and no
current crosses the macro. That is the opposite extreme to the star (the macro's own
pin metal, which in silicon has finite resistance, carries nothing), and the
conservative one for the metal outside the macro. The macro is not changed:
only how the analysis attaches its load.

    em_sp_macro.py IN.sp OUT.sp      (IN's directory must hold shapes.csv)
Standard-cell rail pins (em_rails.py's rule) are left alone; run
em_sp_pin1.py first for those."""
import os, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from em_rails import Rails, cell_pin_rail, g
lines = open(sys.argv[1]).read().splitlines()
net = os.path.basename(sys.argv[1]).split(".")[0]
if net not in ("VDD", "VSS"):
    # the net comes from the file name; any other name finds no rails and leaves every pin as written
    sys.exit(f"ERROR: {sys.argv[1]}: file name must start with the net (VDD.sp, VSS.sp, VSS.x.sp), got '{net}'")
rails = Rails(os.path.join(os.path.dirname(sys.argv[1]), "shapes.csv"), net)
nbr = collections.defaultdict(list); load = collections.Counter(); iline = {}
for i, l in enumerate(lines):
    t = l.split()
    if not t: continue
    if t[0][0] == "R": nbr[t[1]].append((t[2], i)); nbr[t[2]].append((t[1], i))
    elif t[0][0] == "I": load[t[1]] += float(t[4]); iline[t[1]] = i
macros = [n for n in nbr if n.startswith("ITermNode") and cell_pin_rail(rails, [g(m) for m, _ in nbr[n]]) is None]
drop = set(); add = []
star_links = set(i for p in macros for _, i in nbr[p])
# components of the network without the stars: which reach a supply source
par = {}
def f(x):
    while par.setdefault(x, x) != x: par[x] = par[par[x]]; x = par[x]
    return x
src = set()
for i, l in enumerate(lines):
    t = l.split()
    if not t: continue
    if t[0][0] == "V": src.add(t[1])
    if t[0][0] == "R" and i not in star_links: par[f(t[1])] = f(t[2])
live = {f(x) for x in src}
dead_nodes = set(); dead_lines = set()
for p in macros:
    ends = [m for m, _ in nbr[p]]
    on = [m for m in ends if f(m) in live]
    if not on: sys.exit(f"ERROR: {p} reaches the grid only through its star")
    # MACRO_REGION=left|right|low|high: sensitivity to where the macro draws its
    # current, all of it through the connections in the outer 10% on that side.
    reg = os.environ.get("MACRO_REGION", "")
    if reg:
        xy = {m: g(m)[2:4] for m in on}
        ax = 0 if reg in ("left", "right") else 1
        lo = min(v[ax] for v in xy.values()); hi = max(v[ax] for v in xy.values()); band = 0.1 * (hi - lo)
        sel = [m for m in on if (xy[m][ax] <= lo + band if reg in ("left", "low") else xy[m][ax] >= hi - band)]
        on_all = on; on = sel or on
    drop.update(i for _, i in nbr[p])
    if p in iline: drop.add(iline[p])
    share = load.get(p, 0.0) / len(on)
    for m in on: add.append(f"Imacro_{len(add)} {m} 0 DC {share:.6e}")
    dead_nodes.update(m for m in ends if f(m) not in live)
    print(f"  {p}: {load.get(p, 0) * 1e3:.3f} mA over {len(on)} of {len(ends)} pin nodes that reach the grid without the star")
# pin metal that only the star connected carries nothing now: drop it
for i, l in enumerate(lines):
    t = l.split()
    if t and t[0][0] in "RI" and (f(t[1]) not in live) and t[1] not in src:
        if t[0][0] == "R" or t[1] in dead_nodes: drop.add(i)
out = [l for i, l in enumerate(lines) if i not in drop] + add
open(sys.argv[2], "w").write("\n".join(out) + "\n")
print(f"{sys.argv[1]}: {len(macros)} macro pins, {sum(len(nbr[p]) for p in macros)} star links removed, "
      f"{sum(load.get(p, 0) for p in macros) * 1e3:.3f} mA spread over the pin nodes that reach the grid")
