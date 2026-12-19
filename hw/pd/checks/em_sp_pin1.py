"""Rewrite a PDNSim netlist so each cell pin (ITermNode) connects to its rail
at one node only: the nearest of the nodes PDNSim tied it to.

PDNSim ties a cell's supply pin to every rail node under the pin with 1 mOhm.
Abutting cells then form a chain of near-zero links along the rail, so the
rail carries current hundreds of um sideways and all of it is reported in the
short rail pieces between two cells' pins. In silicon the pin is the rail's own
0.6 um Metal1, with the rail's resistance. One link per pin keeps each load
where it is and removes the bridges.   em_sp_pin1.py IN.sp OUT.sp
A pin is a standard-cell rail pin when every node it is tied to is a Metal1
grid node on one physical rail (em_rails.py, with IN.sp's shapes.csv); macro,
multi-row and off-rail pins are left as PDNSim wrote them, and counted.
PICK=nearest (default) | farthest | middle chooses which link is kept, to show
how much the result depends on that choice."""
import os, re, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from em_rails import Rails, cell_pin_rail, g as rg
P = re.compile(r"(?:ITermNode|Node)_(Metal\d)_(-?\d+)_(-?\d+)")
lines = open(sys.argv[1]).read().splitlines()
links = collections.defaultdict(list)
for i, l in enumerate(lines):
    t = l.split()
    if len(t) >= 4 and t[0][0] == "R" and (t[1].startswith("ITermNode") != t[2].startswith("ITermNode")):
        it, nd = (t[1], t[2]) if t[1].startswith("ITermNode") else (t[2], t[1])
        a, b = P.match(it), P.match(nd)
        if a and b:
            d = abs(int(a.group(2)) - int(b.group(2))) + abs(int(a.group(3)) - int(b.group(3)))
            links[it].append((d, i, b.group(1), b.group(3)))
net = os.path.basename(sys.argv[1]).split(".")[0]
if net not in ("VDD", "VSS"):
    # the net comes from the file name; any other name finds no rails and leaves every pin as written
    sys.exit(f"ERROR: {sys.argv[1]}: file name must start with the net (VDD.sp, VSS.sp, VSS.x.sp), got '{net}'")
rails = Rails(os.path.join(os.path.dirname(sys.argv[1]), "shapes.csv"), net)
drop = set(); kept = collections.Counter()
for it, ls in links.items():
    rr = cell_pin_rail(rails, [rg(lines[i].split()[1] if lines[i].split()[2] == it else lines[i].split()[2]) for _, i, _, _ in ls])
    if rr is None:
        kept["macro, multi-row or off-rail pin"] += 1; continue
    ls.sort()
    k = {"nearest": 0, "farthest": len(ls) - 1, "middle": len(ls) // 2}[os.environ.get("PICK", "nearest")]
    drop.update(l[1] for j, l in enumerate(ls) if j != k)
print(f"pins left as PDNSim wrote them: {dict(kept)}")
# Put back any dropped link whose removal leaves a node island without a source.
par = {}
def f(x):
    while par.setdefault(x, x) != x: par[x] = par[par[x]]; x = par[x]
    return x
src = set()
for i, l in enumerate(lines):
    t = l.split()
    if not t: continue
    if t[0][0] == "V": src.add(t[1])
    if t[0][0] == "R" and i not in drop: par[f(t[1])] = f(t[2])
live = {f(x) for x in src}
back = 0
for i in sorted(drop):
    t = lines[i].split(); a, b = f(t[1]), f(t[2])
    if (a in live) != (b in live) or (a not in live and b not in live and a != b):
        par[a] = b; drop.discard(i); back += 1
        if a in live or b in live: live.add(f(b))
print(f"restored {back} links to keep every node connected")
open(sys.argv[2], "w").write("\n".join(l for i, l in enumerate(lines) if i not in drop) + "\n")
print(f"{sys.argv[1]}: {len(links)} pins, dropped {len(drop)} of {sum(len(v) for v in links.values())} pin links")
