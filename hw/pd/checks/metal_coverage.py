# Metal coverage (drawn + dummy, datatype 0 and 4) of a GDS over its largest top
# cell's bounding box. GF180 rules M1.4..M5.4 / MT.3 want > 30% over the die.
#   klayout -b -r hw/pd/checks/metal_coverage.py -rd gds=<file.gds>
# Metal coverage (drawn + dummy) over the top cell's bounding box.
import pya as db
ly = db.Layout(); ly.read(gds); top = max(ly.top_cells(), key=lambda c: c.bbox().area()); box = top.bbox()
area = box.width() * box.height()
for name, l in [("Metal1", 34), ("Metal2", 36), ("Metal3", 42), ("Metal4", 46), ("Metal5", 81)]:
    r = db.Region()
    for dt in (0, 4):
        li = ly.find_layer(l, dt)
        if li is not None:
            for c in ly.top_cells():
                r += db.Region(c.begin_shapes_rec(li))
    print(f"tops={[c.name for c in ly.top_cells()]} " if name == "Metal1" else "", end=""); print(f"{name}: {100 * r.merged().area() / area:5.1f} %")
