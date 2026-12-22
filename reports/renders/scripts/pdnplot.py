import re, sys, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle
from matplotlib.collections import PatchCollection
deff, out = sys.argv[1], sys.argv[2]
t = open(deff).read(); u = 2000.0
sp = t[t.index("SPECIALNETS "):t.index("END SPECIALNETS")]
shapes = []; vias = []; cur = None
for l in sp.splitlines():
    m = re.match(r"\s*- (\S+)", l)
    if m: cur = m.group(1)
    if cur not in ("VDD", "VSS"): continue
    m = re.search(r"(Metal\d) (\d+) \+ SHAPE \S+ \( (-?\d+) (-?\d+) \) \( (\S+) (\S+) \)", l)
    if m:
        lay, w, x1, y1, x2, y2 = m.groups(); w = int(w) / u
        x1, y1 = int(x1) / u, int(y1) / u
        x2 = x1 if x2 == "*" else int(x2) / u; y2 = y1 if y2 == "*" else int(y2) / u
        if x1 == x2: r = (x1 - w / 2, min(y1, y2), w, abs(y2 - y1))
        else: r = (min(x1, x2), y1 - w / 2, abs(x2 - x1), w)
        shapes.append((cur, lay, r)); continue
    m = re.search(r"\( (-?\d+) (-?\d+) \) (\S*via(\d)\S*)", l, re.I)
    if m: vias.append((cur, int(m.group(4)), int(m.group(1)) / u, int(m.group(2)) / u, m.group(3)))
comp = t[t.index("\nCOMPONENTS"):t.index("END COMPONENTS")]
srams = [(int(x) / u, int(y) / u) for x, y in re.findall(r"sram1024x8m8wm1 \+ \w+ \( (\d+) (\d+) \)", comp)]
pins = t[t.index("\nPINS "):t.index("END PINS")]
fingers = []
for blk in re.split(r"\n\s*- ", pins)[1:]:
    n = blk.split()[0]
    if n not in ("VDD", "VSS"): continue
    for m in re.finditer(r"LAYER \S+ \( (-?\d+) (-?\d+) \) \( (-?\d+) (-?\d+) \)\s+\+ FIXED \( (-?\d+) (-?\d+) \)", blk):
        a, b, c, d, x, y = map(int, m.groups()); fingers.append((n, (x + a) / u, (y + b) / u, (c - a) / u, (d - b) / u))
COL = {"VDD": "#e0302a", "VSS": "#2a6fe0"}
ALPHA = {"Metal1": 0.35, "Metal2": 0.5, "Metal3": 0.5, "Metal4": 0.75, "Metal5": 0.55}
NEW = [499.75, 518.91, 816.71, 1133.67, 1152.83, 1450.63]
def draw(ax, layers, box, title, show_vias=()):
    x0, y0, x1, y1 = box
    for lay in layers:
        for net in ("VSS", "VDD"):
            ps = [Rectangle(r[:2], r[2], r[3]) for n, l, r in shapes if n == net and l == lay and r[0] < x1 and r[0] + r[2] > x0 and r[1] < y1 and r[1] + r[3] > y0]
            ax.add_collection(PatchCollection(ps, facecolor=COL[net], edgecolor="none", alpha=ALPHA[lay]))
    for n, k, x, y, name in vias:
        if k in show_vias and x0 < x < x1 and y0 < y < y1:
            ax.plot(x, y, marker="s", ms=1.6 if (x1 - x0) > 300 else 4, color="#111" if not name.startswith("se_") else "#1fa83a", lw=0)
    for x, y in srams:
        ax.add_patch(Rectangle((x, y), 301.3, 515.81, fill=False, ec="#444", lw=1.2, ls="--"))
    for n, x, y, w, h in fingers:
        ax.add_patch(Rectangle((x, y), max(w, 3), h, color=COL[n], lw=0))
    for x in NEW:
        if x0 < x < x1: ax.axvspan(x, x + 5.04, color="#1fa83a", alpha=0.18, lw=0)
    ax.set_xlim(x0, x1); ax.set_ylim(y0, y1); ax.set_aspect("equal"); ax.set_title(title, fontsize=11)
    ax.set_xlabel("x (µm)"); ax.set_ylabel("y (µm)")
fig, axs = plt.subplots(1, 2, figsize=(22, 11))
draw(axs[0], ["Metal4", "Metal5"], (0, 0, 1620, 1620), "Power grid, Metal4 (vertical) + Metal5 (horizontal)\nred VDD, blue VSS, dashed = SRAM macros, green bands = new SRAM edge straps")
draw(axs[1], ["Metal1", "Metal2", "Metal3", "Metal4", "Metal5"], (0, 0, 1620, 1620), "All power layers Metal1-Metal5 (Metal1 rails faint)")
fig.tight_layout(); fig.savefig(out + "_overview.png", dpi=110)
fig, axs = plt.subplots(1, 2, figsize=(22, 11))
draw(axs[0], ["Metal2", "Metal3", "Metal4", "Metal5"], (0, 0, 230, 230), "West supply entry: 12 template fingers (x=0), bridges, under-ring stack, entry straps", show_vias=(2, 3, 4))
draw(axs[1], ["Metal3", "Metal4", "Metal5"], (470, 0, 560, 90), "SRAM edge straps (new, signoff7): Metal4 over the macro's Metal3 tabs\ngreen squares = new Via3 arrays, black = existing vias", show_vias=(3, 4))
fig.tight_layout(); fig.savefig(out + "_zoom.png", dpi=110)
import collections; print(collections.Counter(l for _,l,_ in shapes)); print("shapes", len(shapes), "vias", len(vias), "srams", len(srams), "fingers", len(fingers))
