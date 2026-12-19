"""Current in the west Metal4 core ring next to the supply entry.

All supply current enters through six Metal2 fingers per net (A12_ACE.def), bridged
onto the ring. The ring's only exits from the finger zone are along the ring to the
nearest Metal5 crossings; treating those as ideal sinks gives each finger's split
in inverse proportion to distance (uniform 1-D line), an upper bound on the busier
branch. Limit: Metal4 DC 0.67 mA/um (techlef DCCURRENTDENSITY), ring width 5 um."""
DEF_UNITS = 200
fingers = {}  # Metal2 finger y spans from A12_ACE.def, um
import os
import re
t = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../integration/A12/project_defs/ACE/A12_ACE.def")).read()
for net in ("VDD", "VSS"):
    blk = re.search(r"- %s \+ NET.*?\+ FIXED" % net, t, re.S).group(0)
    fingers[net] = sorted((int(a) / DEF_UNITS, int(b) / DEF_UNITS) for _, a, _, b in
                          re.findall(r"LAYER Metal2 \( (\d+) (\d+) \) \( (\d+) (\d+) \)", blk))
exits = {"VDD": (31.88, 211.88), "VSS": (4.18, 121.88)}   # Metal5 crossings (strap / ring side)
LIMIT = 0.67 * 5.0                                         # mA per ring branch
# Chip current in mA: arguments "I:label" (from power.tcl on the layout), else the
# 16 Dec 2026 hzfix figures.
import sys
cases = [(float(x.split(":", 1)[0]), x.split(":", 1)[1] if ":" in x else "") for x in sys.argv[1:]] or \
        [(7.5, "tt, default activity"), (8.0, "ff 3.6 V, default activity"),
         (17.9, "ff 3.6 V, every net 0.5/cycle"), (30.0, "PDNSim's 108 mW case")]
for I, what in cases:
    row = []
    for net in ("VDD", "VSS"):
        lo, hi = exits[net]
        up = sum(I / 6 * ((a + b) / 2 - lo) / (hi - lo) for a, b in fingers[net])
        worst = max(up, I - up)
        row.append(f"{net} {worst:5.2f} mA ({worst / LIMIT:4.2f}x)")
    print(f"I = {I:4.1f} mA [{what:30s}]  busier branch: " + "   ".join(row))
print("ring branch DC limit:", LIMIT, "mA")
