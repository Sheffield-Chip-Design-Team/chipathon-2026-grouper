# KLayout: highlight the differences between two GDS files on one layer group.
#   klayout -z -r diff_render.py -rd new=<gds> -rd old=<gds> -rd layers=34/0,22/0 -rd out=<png> [-rd w=1800 -rd h=1800] [-rd grow=2]
# grow (um) widens the drawn added/removed shapes only, so thin changes stay visible at full-die scale;
# the printed areas are always the true ones.
# Unchanged geometry (in both) is drawn grey, geometry only in `new` green, only in `old` magenta.
# Prints one line: DIFF <layers> area_new area_old common added removed (um^2).
import pya
new = globals()["new"]; old = globals()["old"]; out = globals()["out"]
W = int(globals().get("w", "1800")); H = int(globals().get("h", "1800"))
LS = [tuple(map(int, x.split("/"))) for x in globals()["layers"].split(",")]
def region(path):
    ly = pya.Layout(); ly.read(path); top = ly.top_cell(); r = pya.Region()
    for l, d in LS:
        li = ly.find_layer(l, d)
        if li is not None: r += pya.Region(top.begin_shapes_rec(li))
    return ly.dbu, r.merged()
dbu, a = region(new); _, b = region(old)
common = a & b; added = a - b; removed = b - a
um2 = lambda r: r.area() * dbu * dbu
print("DIFF %s new %.0f old %.0f common %.0f added %.0f removed %.0f" % (globals()["layers"], um2(a), um2(b), um2(common), um2(added), um2(removed)))
g = float(globals().get("grow", "0"))
if g > 0:
    gi = int(round(g / dbu)); added = added.sized(gi) - common; removed = removed.sized(gi) - common
o = pya.Layout(); o.dbu = dbu; c = o.create_cell("diff")
for (n, r) in ((1, common), (2, removed), (3, added)):
    c.shapes(o.layer(n, 0)).insert(r)
p = out + ".gds"; o.write(p)
lv = pya.LayoutView(); lv.set_config("background-color", "#101014"); lv.set_config("grid-visible", "false")
lv.load_layout(p, True); lv.max_hier(); lv.clear_layers()
for n, col in ((1, 0x4a4a52), (2, 0xff2bd6), (3, 0x2bff5a)):
    lp = pya.LayerPropertiesNode(); lp.source = f"{n}/0@1"; lp.fill_color = col; lp.frame_color = col
    lp.dither_pattern = 0; lp.width = 0; lp.transparent = False; lp.visible = True
    lv.insert_layer(lv.end_layers(), lp)
# keep the die frame: zoom to the larger of the two layouts' extents
lv.zoom_box(pya.DBox(0, 0, 1620, 1620)); lv.save_image(out, W, H)
import os; os.remove(p)
