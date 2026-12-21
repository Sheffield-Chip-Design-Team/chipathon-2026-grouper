"""Highlight the power-network differences between two DEFs.
   python3 power_diff.py <new.def> <old.def> <out.png>
VDD/VSS special-net wires, vias and supply pins in both are grey, only in new green, only in old magenta."""
import re, sys, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle
from matplotlib.collections import PatchCollection
def read(path):
    t = open(path).read(); u = float(re.search(r"UNITS DISTANCE MICRONS (\d+)", t).group(1))
    sp = t[t.index("SPECIALNETS "):t.index("END SPECIALNETS")]; wires, vias, cur = set(), set(), None
    for l in sp.splitlines():
        m = re.match(r"\s*- (\S+)", l)
        if m: cur = m.group(1)
        if cur not in ("VDD", "VSS"): continue
        m = re.search(r"(Metal\d) (\d+) \+ SHAPE \S+ \( (-?\d+) (-?\d+) \) \( (\S+) (\S+) \)", l)
        if m:
            lay, w, x1, y1, x2, y2 = m.groups(); w = int(w) / u; x1, y1 = int(x1) / u, int(y1) / u
            x2 = x1 if x2 == "*" else int(x2) / u; y2 = y1 if y2 == "*" else int(y2) / u
            r = (x1 - w / 2, min(y1, y2), w, abs(y2 - y1)) if x1 == x2 else (min(x1, x2), y1 - w / 2, abs(x2 - x1), w)
            wires.add((cur, lay) + tuple(round(v, 3) for v in r)); continue
        m = re.search(r"\( (-?\d+) (-?\d+) \) (\S*via\S*)", l, re.I)
        if m: vias.add((cur, m.group(3), int(m.group(1)) / u, int(m.group(2)) / u))
    pins = set(); ps = t[t.index("\nPINS "):t.index("END PINS")]
    for blk in re.split(r"\n\s*- ", ps)[1:]:
        n = blk.split()[0]
        if n not in ("VDD", "VSS"): continue
        for m in re.finditer(r"LAYER (\S+) \( (-?\d+) (-?\d+) \) \( (-?\d+) (-?\d+) \)\s+\+ FIXED \( (-?\d+) (-?\d+) \)", blk):
            lay, a, b, c, d, x, y = m.groups(); a, b, c, d, x, y = map(int, (a, b, c, d, x, y))
            pins.add((n, lay, (x + a) / u, (y + b) / u, (c - a) / u, (d - b) / u))
    return wires, vias, pins
N, O = read(sys.argv[1]), read(sys.argv[2])
names = ("wires", "vias", "supply pins")
stats = [(k, len(n & o), len(n - o), len(o - n)) for k, n, o in zip(names, N, O)]
for s in stats: print("POWER %s common %d added %d removed %d" % s)
fig, ax = plt.subplots(figsize=(11, 11)); ax.set_facecolor("#101014")
groups = ((N[0] & O[0], "#5a5a66"), (O[0] - N[0], "#ff2bd6"), (N[0] - O[0], "#2bff5a"))
for sel, col in groups:
    ax.add_collection(PatchCollection([Rectangle(w[2:4], w[4], w[5]) for w in sel], facecolor=col, edgecolor="none", alpha=0.9))
for sel, col in ((O[1] - N[1], "#ff2bd6"), (N[1] - O[1], "#2bff5a")):
    xs = [v[2] for v in sel]; ys = [v[3] for v in sel]
    if xs: ax.plot(xs, ys, "s", ms=4, color=col, lw=0)
for sel, col in ((N[2] & O[2], "#c8c8d0"), (O[2] - N[2], "#ff2bd6"), (N[2] - O[2], "#2bff5a")):
    for p in sel: ax.add_patch(Rectangle((p[2], p[3]), max(p[4], 6), p[5], color=col, lw=0))
ax.set_xlim(0, 1620); ax.set_ylim(0, 1620); ax.set_aspect("equal")
ax.set_title("Power network (VDD/VSS wires, vias, supply pins): grey unchanged, green added, magenta removed\n" +
             ", ".join("%s: %d unchanged, %d added, %d removed" % s for s in stats), fontsize=10)
ax.set_xlabel("x (µm)"); ax.set_ylabel("y (µm)"); fig.tight_layout(); fig.savefig(sys.argv[3], dpi=110)
