"""Signal nets whose routing (Metal1/Metal2 wires, Via1/Via2) comes within BLOAT
of the new channel straps. Usage: channel_hits.py DEF new_straps.txt [bloat_um]"""
import re, sys
deff, strapf = sys.argv[1], sys.argv[2]
bloat = float(sys.argv[3]) if len(sys.argv) > 3 else 0.5
t = open(deff).read()
u = int(re.search(r'UNITS DISTANCE MICRONS (\d+)', t).group(1))
B = int(bloat * u)
straps = []
for line in open(strapf):
    n, x1, y1, x2, y2 = line.split()
    straps.append((int(x1) - B, int(y1) - B, int(x2) + B, int(y2) + B))
def hits(box):
    return any(box[0] < s[2] and box[2] > s[0] and box[1] < s[3] and box[3] > s[1] for s in straps)
body = t[t.index('\nNETS'):t.index('END NETS')]
out = set(); half = {'Metal1': 0.3, 'Metal2': 0.3}
for blk in re.split(r'\n\s*- ', body)[1:]:
    name = blk.split()[0]
    for stmt in re.split(r'\+ ROUTED|\bNEW\b', blk)[1:]:
        m = re.match(r'\s*(\S+)', stmt); lay = m.group(1)
        pts = re.findall(r'\( (-?\d+|\*) (-?\d+|\*)(?: -?\d+)? \)', stmt)
        tail = stmt[stmt.rfind(')') + 1:].split()
        xs, ys, px, py = [], [], None, None
        for x, y in pts:
            px = px if x == '*' else int(x); py = py if y == '*' else int(y); xs.append(px); ys.append(py)
        if not xs: continue
        h = int(0.2 * u)   # wire half-width / via landing half-size, with margin
        boxes = []
        if lay in ('Metal1', 'Metal2') and len(xs) > 1:
            boxes.append((min(xs) - h, min(ys) - h, max(xs) + h, max(ys) + h))
        via = tail[0] if tail and not tail[0].startswith(('+', ';', 'RECT')) else None
        if via and re.match(r'(?i)via[12]', via):
            boxes.append((xs[-1] - h, ys[-1] - h, xs[-1] + h, ys[-1] + h))
        if lay in ('Metal1', 'Metal2') and 'RECT' in stmt:
            r = re.search(r'RECT \( (-?\d+) (-?\d+) (-?\d+) (-?\d+) \)', stmt)
            if r:
                a, b, c, d = map(int, r.groups()); boxes.append((xs[-1] + a, ys[-1] + b, xs[-1] + c, ys[-1] + d))
        if any(hits(bx) for bx in boxes):
            out.add(name); break
print('\n'.join(sorted(out)))
print(f"{len(out)} nets", file=sys.stderr)
