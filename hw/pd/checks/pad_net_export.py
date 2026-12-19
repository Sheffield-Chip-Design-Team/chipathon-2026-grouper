# KLayout batch script: export the supply net of an IO pad cell that its
# core-side Metal2 fingers belong to, for em_psm_check.py's pad model.
#
#   klayout -b -r pad_net_export.py -rd gds=<io gds> -rd cell=<pad cell> -rd out=<csv>
#
# The net is grown from the Metal2 shapes on the cell's top edge (the fingers)
# through Via2/Via3/Via4 and Metal2-Metal5 until it stops changing. Metal1 and
# the devices are left out (the grid above them carries the current). Output
# rows, in um in the pad's own coordinates (fingers on the top edge):
#   cell,<width>,<height>
#   wire,<layer>,x1,y1,x2,y2      net metal, as rectangles
#   via,<layer>,x1,y1,x2,y2       each cut of the net
#   bond,x1,y1,x2,y2              the pad opening (layer 37/0)
import pya

gds = globals()["gds"]; cell = globals()["cell"]; out = globals()["out"]
ly = pya.Layout(); ly.read(gds)
top = ly.cell(cell)
if top is None: raise SystemExit(f"no cell {cell}")
L = {"Metal2": (36, 0), "Via2": (38, 0), "Metal3": (42, 0), "Via3": (40, 0),
     "Metal4": (46, 0), "Via4": (41, 0), "Metal5": (81, 0), "Pad": (37, 0)}
R = {}
for n, (l, d) in L.items():
    li = ly.find_layer(l, d)
    R[n] = pya.Region(top.begin_shapes_rec(li)) if li is not None else pya.Region()
    if not n.startswith("Via"): R[n].merge()
bb = top.bbox(); dbu = ly.dbu
W, H = bb.right * dbu, bb.top * dbu
# fingers: Metal2 touching the top edge
edge = pya.Region(pya.Box(bb.left, bb.top - 1, bb.right, bb.top))
net = {"Metal2": R["Metal2"].interacting(edge)}
for k in ("Metal3", "Metal4", "Metal5", "Via2", "Via3", "Via4"): net[k] = pya.Region()
stack = [("Metal2", "Via2", "Metal3"), ("Metal3", "Via3", "Metal4"), ("Metal4", "Via4", "Metal5")]
while True:
    before = sum(net[k].count() for k in net)
    for lo, v, hi in stack:
        net[v] = R[v].interacting(net[lo]) + R[v].interacting(net[hi])
        net[v].merge()
        net[hi] = R[hi].interacting(net[v]) + net[hi]; net[hi].merge()
        net[lo] = R[lo].interacting(net[v]) + net[lo]; net[lo].merge()
    if sum(net[k].count() for k in net) == before: break
with open(out, "w") as f:
    f.write(f"cell,{W:.3f},{H:.3f}\n")
    for k in ("Metal2", "Metal3", "Metal4", "Metal5"):
        for poly in net[k].each():
          for p in poly.decompose_trapezoids(0):
            b = p.bbox()          # trapezoids of Manhattan metal are rectangles
            f.write(f"wire,{k},{b.left*dbu:.3f},{b.bottom*dbu:.3f},{b.right*dbu:.3f},{b.top*dbu:.3f}\n")
    for k in ("Via2", "Via3", "Via4"):
        for p in R[k].interacting(net[k]).each():
            b = p.bbox()
            f.write(f"via,{k},{b.left*dbu:.3f},{b.bottom*dbu:.3f},{b.right*dbu:.3f},{b.top*dbu:.3f}\n")
    for p in R["Pad"].each():
        b = p.bbox()
        f.write(f"bond,{b.left*dbu:.3f},{b.bottom*dbu:.3f},{b.right*dbu:.3f},{b.top*dbu:.3f}\n")
print(cell, "net:", {k: net[k].count() for k in net})
