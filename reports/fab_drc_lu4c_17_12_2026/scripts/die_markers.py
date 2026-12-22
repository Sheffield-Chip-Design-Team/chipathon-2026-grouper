# KLayout: which design cells lie under a rule's markers on an organisers' die, and do the markers sit on
# PMOS diffusion in an N-well (COMP & P+ & NWELL, within 3 dbu)?
#   klayout -z -r die_markers.py -rd gds=<die.gds> -rd db=<markers.lyrdb> [-rd rule=LU.4c]
import re, xml.etree.ElementTree as ET, pya
rule = globals().get("rule", "LU.4c")
ly = pya.Layout(); ly.read(gds); top = ly.top_cell(); dbu = ly.dbu
E = []
for i in ET.parse(db).getroot().find("items"):
    if rule in i.findtext("category"):
        E.append(pya.DEdge(*map(float, re.findall(r"-?[\d.]+", i.find("values")[0].text))))
box = pya.DBox()
for e in E: box += e.bbox()
print("MARKERS %d %s in %s um" % (len(E), rule, box))
cover = set(); it = pya.RecursiveInstanceIterator(ly, top)
while not it.at_end():
    b = it.inst_cell().dbbox().transformed(it.dtrans() * it.current_inst_element().inst().dcplx_trans)
    if b.contains(box.p1) and b.contains(box.p2): cover.add(it.inst_cell().name)
    it.next()
print("COVERING", ", ".join(sorted(cover)))
def R(l): return pya.Region(top.begin_shapes_rec_overlapping(ly.find_layer(l, 0), box.enlarged(20, 20).to_itype(dbu))).merged()
p = (R(22) & R(31) & R(21)).sized(3)
print("ON PMOS DIFFUSION %d of %d" % (sum(1 for e in E if (pya.Edges([e.to_itype(dbu)]) - pya.Edges([e.to_itype(dbu)]).inside_part(p)).is_empty()), len(E)))
