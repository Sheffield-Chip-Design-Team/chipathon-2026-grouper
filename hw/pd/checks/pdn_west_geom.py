"""Geometry self-check of the supply grid exported by em_psm_entry.tcl
(shapes.csv), for the west-edge supply entry (eco/ace_pdn_west.tcl):
  * VDD-VSS spacing on each metal layer inside --box (default the west band
    x 0..20 um, full height): overlap is a short, and spacing under the
    layer's minimum (techlef SPACING) is a DRC error;
  * every via array: its metal on both layers lies inside same-net wires.
Not a DRC deck: sign-off DRC/LVS on the real run still decides.

    python3 pdn_west_geom.py OUTDIR [--box x1,y1,x2,y2]
"""
import collections, csv, os, re, sys

D = sys.argv[1]
BOX = (0.0, 0.0, 20.0, 1620.0)
for i, a in enumerate(sys.argv):
    if a == "--box": BOX = tuple(float(v) for v in sys.argv[i + 1].split(","))
from pdkroot import pdk_root  # open_pdks gf180mcuD 354ca965 (hw/pd/checks/pdkroot.py)
PDK = pdk_root()
TLEF = open(f"{PDK}/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/techlef/gf180mcu_fd_sc_mcu7t5v0__nom.tlef").read()
SPC = {}
for m in re.finditer(r"^LAYER (Metal\d)\s*$(.*?)^END \1", TLEF, re.S | re.M):
    sp_ = re.search(r"^\s*SPACING ([\d.]+) ;", m.group(2), re.M)
    if sp_: SPC[m.group(1)] = float(sp_.group(1))
BELOW = {"Via1": "Metal1", "Via2": "Metal2", "Via3": "Metal3", "Via4": "Metal4"}
ABOVE = {"Via1": "Metal2", "Via2": "Metal3", "Via3": "Metal4", "Via4": "Metal5"}
wires = collections.defaultdict(list); vias = []
for net, kind, lay, x1, y1, x2, y2, cuts in csv.reader(open(f"{D}/shapes.csv")):
    b = tuple(int(v) / 2000 for v in (x1, y1, x2, y2))
    if b[2] < BOX[0] or b[0] > BOX[2] or b[3] < BOX[1] or b[1] > BOX[3]: continue
    if kind == "wire": wires[(net, lay)].append(b)
    elif kind == "via": vias.append((net, lay, b))
bad = 0
for lay, sp_ in sorted(SPC.items()):
    A, B = wires[("VDD", lay)], wires[("VSS", lay)]
    worst = None
    for a in A:
        for b in B:
            dx = max(b[0] - a[2], a[0] - b[2], 0); dy = max(b[1] - a[3], a[1] - b[3], 0)
            if dx > 3 or dy > 3: continue
            ov = b[0] < a[2] and a[0] < b[2] and b[1] < a[3] and a[1] < b[3]
            d = -1.0 if ov else (dx ** 2 + dy ** 2) ** .5
            if worst is None or d < worst[0]: worst = (d, a, b)
    if worst and worst[0] < sp_:
        bad += 1
        print(f"{lay}: VDD-VSS {'SHORT' if worst[0] < 0 else f'{worst[0]:.3f} um < {sp_}'}  VDD {worst[1]}  VSS {worst[2]}")
    else:
        print(f"{lay}: min VDD-VSS spacing {worst[0] if worst else 'n/a'} (rule {sp_})")
# Via metal enclosure: the via's bbox is its enclosure metal; it must be inside
# same-net wire on the layer below and the layer above (one shape, or two
# abutting ones).


def covered(b, boxes):
    hits = [w for w in boxes if w[0] <= b[2] and b[0] <= w[2] and w[1] <= b[3] and b[1] <= w[3]]
    if any(w[0] <= b[0] + 1e-6 and w[1] <= b[1] + 1e-6 and w[2] >= b[2] - 1e-6 and w[3] >= b[3] - 1e-6 for w in hits): return True
    # union of the overlapping shapes on a fine grid
    step = 0.01; nx = int(round((b[2] - b[0]) / step)); ny = int(round((b[3] - b[1]) / step))
    for i in range(0, nx + 1, max(1, nx // 20)):
        for j in range(0, ny + 1, max(1, ny // 20)):
            x = b[0] + i * step; y = b[1] + j * step
            if not any(w[0] - 1e-6 <= x <= w[2] + 1e-6 and w[1] - 1e-6 <= y <= w[3] + 1e-6 for w in hits): return False
    return True


nv = 0
for net, cl, b in vias:
    for lay in (BELOW[cl], ABOVE[cl]):
        if not covered(b, wires[(net, lay)]):
            nv += 1
            if nv <= 10: print(f"  {net} {cl} at {b}: {lay} does not enclose it")
print(f"vias checked {len(vias)}, unenclosed {nv}")
sys.exit(1 if bad or nv else 0)
