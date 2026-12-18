"""Width-aware EM check of a PDNSim -enable_em report.
Wire segment limit = DCCURRENTDENSITY (mA/um) x width of the shape it lies in,
measured across the current direction. Via segment limit = cuts per segment x
0.18 mA (a via array's cuts shared over the PDNSim segments that reach it).
Usage: em_psm_check.py OUTDIR [--top N] [--box x1,y1,x2,y2]"""
import csv, os, sys, collections
J = {"Metal1": .23*1, "Metal2": .67, "Metal3": .67, "Metal4": .67, "Metal5": 1.5}  # mA/um, techlef
J["Metal1"] = None
LIMCUT = 0.18
D = sys.argv[1]; top = 12
box = None
for i, a in enumerate(sys.argv):
    if a == "--top": top = int(sys.argv[i+1])
    if a == "--box": box = [float(v) for v in sys.argv[i+1].split(",")]
def techj():
    import re
    t = open(os.environ.get("PDK_ROOT", "/Users/el1mre/Documents/Grouper/gf180mcu") + "/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/techlef/gf180mcu_fd_sc_mcu7t5v0__nom.tlef").read()
    for m in re.finditer(r"LAYER (Metal\d)\s.*?DCCURRENTDENSITY AVERAGE ([\d.]+)", t, re.S):
        J[m.group(1)] = float(m.group(2))
techj()
shapes = collections.defaultdict(list)   # (net, layer) -> boxes um
vias = collections.defaultdict(list)     # (net, cutlayer) -> [box, cuts]
for net, kind, lay, x1, y1, x2, y2, cuts in csv.reader(open(f"{D}/shapes.csv")):
    b = tuple(int(v) / 2000 for v in (x1, y1, x2, y2))
    if kind == "wire": shapes[(net, lay)].append(b)
    else: vias[(net, lay)].append([b, int(cuts)])
CUT = {("Metal1","Metal2"):"Via1",("Metal2","Metal3"):"Via2",("Metal3","Metal4"):"Via3",("Metal4","Metal5"):"Via4"}
def inside(b, x, y, e=0.01): return b[0]-e <= x <= b[2]+e and b[1]-e <= y <= b[3]+e
rows = []
for net in ("VDD", "VSS"):
    r = csv.reader(open(f"{D}/em_{net}.rpt")); next(r)
    viaseg = collections.defaultdict(list)
    for l0, x0, y0, l1, x1, y1, c in r:
        x0, y0, x1, y1, c = float(x0), float(y0), float(x1), float(y1), abs(float(c)) * 1e3
        if box and not (inside(box, x0, y0) or inside(box, x1, y1)): continue
        if l0 == l1:
            if J.get(l0) is None or c < 0.05: continue
            mx, my = (x0+x1)/2, (y0+y1)/2
            horiz = abs(y1-y0) < abs(x1-x0)
            ws = [ (b[3]-b[1]) if horiz else (b[2]-b[0]) for b in shapes[(net, l0)] if inside(b, mx, my)]
            w = max(ws) if ws else float("nan")
            rows.append((c/(J[l0]*w), net, l0, f"{x0:.2f},{y0:.2f}-{x1:.2f},{y1:.2f}", c, f"w {w:.2f} lim {J[l0]*w:.2f}"))
        else:
            key = tuple(sorted((l0, l1), key=lambda s: int(s[-1])))
            cl = CUT.get(key)
            cand = [i for i, (b, n) in enumerate(vias[(net, cl)]) if inside(b, x0, y0, .6) or inside(b, x1, y1, .6)]
            if not cand: continue
            viaseg[(cl, cand[0])].append((c, f"{x0:.2f},{y0:.2f}"))
    # Group touching via arrays of one cut layer into junctions; a junction's
    # cuts are shared over the PDNSim segments that land in it.
    for cl in set(k[0] for k in viaseg):
        arr = vias[(net, cl)]
        parent = list(range(len(arr)))
        def find(i):
            while parent[i] != i: parent[i] = parent[parent[i]]; i = parent[i]
            return i
        idx = sorted(set(i for (c2, i) in viaseg if c2 == cl))
        allidx = list(range(len(arr)))
        for a in range(len(arr)):
            ba = arr[a][0]
            for b in range(a+1, len(arr)):
                bb = arr[b][0]
                if ba[0] <= bb[2]+.05 and bb[0] <= ba[2]+.05 and ba[1] <= bb[3]+.05 and bb[1] <= ba[3]+.05:
                    parent[find(a)] = find(b)
        cuts = collections.Counter(); segs = collections.defaultdict(list)
        for i, (b, n) in enumerate(arr): cuts[find(i)] += n
        for (c2, i), ss in viaseg.items():
            if c2 == cl: segs[find(i)].extend(ss)
        for r_, ss in segs.items():
            per = cuts[r_] / len(ss)
            tot = sum(c for c, _ in ss)
            for c, at in ss:
                if c < 0.05: continue
                rows.append((c/(per*LIMCUT), net, cl, at, c, f"junction {cuts[r_]} cuts, {len(ss)} segs, {tot:.2f} mA, avg {tot/cuts[r_]/LIMCUT:.2f}x"))
rows.sort(reverse=True)
worst = {}
for r in rows:
    k = (r[1], r[2]); worst.setdefault(k, r)
print("worst per net and layer:")
for k in sorted(worst): r = worst[k]; print(f"  {r[1]} {r[2]:7s} {r[0]:5.2f}x  {r[4]:6.2f} mA at {r[3]}  ({r[5]})")
print(f"top {top}:")
for r in rows[:top]: print(f"  {r[0]:5.2f}x {r[1]} {r[2]:7s} {r[4]:6.2f} mA at {r[3]} ({r[5]})")
print("segments over 1.0x:", sum(1 for r in rows if r[0] > 1), " over 0.8x:", sum(1 for r in rows if r[0] > .8))
