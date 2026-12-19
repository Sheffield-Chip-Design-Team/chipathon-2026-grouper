"""Signal nets whose routing touches the new channel power shapes.
Usage: channel_hits_m4.py DEF new_shapes.txt   (lines: layer x1 y1 x2 y2, DEF units)"""
import re, sys
t = open(sys.argv[1]).read(); u = int(re.search(r'UNITS DISTANCE MICRONS (\d+)', t).group(1))
B = int(0.45 * u)        # spacing margin around new metal
H = int(0.2 * u)         # wire half-width / via landing half-size
obs = {}
for line in open(sys.argv[2]):
    l, *c = line.split(); x1, y1, x2, y2 = map(int, c)
    obs.setdefault(l, []).append((x1 - B, y1 - B, x2 + B, y2 + B))
def hit(layer, box):
    return any(box[0] < s[2] and box[2] > s[0] and box[1] < s[3] and box[3] > s[1] for s in obs.get(layer, []))
VL = {'1': ('Metal1', 'Metal2'), '2': ('Metal2', 'Metal3'), '3': ('Metal3', 'Metal4'), '4': ('Metal4', 'Metal5')}
body = t[t.index('\nNETS'):t.index('END NETS')]; out = set()
for blk in re.split(r'\n\s*- ', body)[1:]:
    name = blk.split()[0]
    for stmt in re.split(r'\+ ROUTED|\bNEW\b', blk)[1:]:
        lay = stmt.split()[0]
        pts = re.findall(r'\( (-?\d+|\*) (-?\d+|\*)(?: -?\d+)? \)', stmt)
        xs, ys, px, py = [], [], None, None
        for x, y in pts:
            px = px if x == '*' else int(x); py = py if y == '*' else int(y); xs.append(px); ys.append(py)
        if not xs: continue
        boxes = [(lay, (min(xs) - H, min(ys) - H, max(xs) + H, max(ys) + H))]
        m = re.search(r'\)\s+(\S*[Vv]ia([1-4])\S*)', stmt)
        if m:
            for vl in VL[m.group(2)]: boxes.append((vl, (xs[-1] - H, ys[-1] - H, xs[-1] + H, ys[-1] + H)))
        r = re.search(r'RECT \( (-?\d+) (-?\d+) (-?\d+) (-?\d+) \)', stmt)
        if r:
            a, b, c, d = map(int, r.groups()); boxes.append((lay, (xs[-1] + a, ys[-1] + b, xs[-1] + c, ys[-1] + d)))
        if any(hit(l, bx) for l, bx in boxes):
            out.add(name); break
print('\n'.join(sorted(out))); print(f"{len(out)} nets", file=sys.stderr)
