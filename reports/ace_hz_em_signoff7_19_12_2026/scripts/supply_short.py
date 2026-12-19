# Independent supply-short check on the final GDS, SRAM internals included:
# metal-only connectivity Metal1..Metal5 through Via1..Via4, flat. VDD and VSS
# (the west Metal2 fingers) must be on different nets, and each finger set on one net.
import pya
ly=pya.Layout(); ly.read(gds); top=ly.top_cell(); dbu=ly.dbu
l2n=pya.LayoutToNetlist(pya.RecursiveShapeIterator(ly,top,[]))
L={}
for name,(l,d) in dict(M1=(34,0),V1=(35,0),M2=(36,0),V2=(38,0),M3=(42,0),V3=(40,0),M4=(46,0),V4=(41,0),M5=(81,0)).items():
    L[name]=l2n.make_layer(ly.layer(l,d),name)
for m in "M1 M2 M3 M4 M5".split(): l2n.connect(L[m])
for v in "V1 V2 V3 V4".split(): l2n.connect(L[v])
for a,v,b in [("M1","V1","M2"),("M2","V2","M3"),("M3","V3","M4"),("M4","V4","M5")]:
    l2n.connect(L[a],L[v]); l2n.connect(L[v],L[b])
l2n.extract_netlist()
def um(x): return int(round(x/dbu))
fing={"VSS":[(16.36,25.86),(28.76,39.01),(40.61,50.86),(54.14,64.39),(65.99,76.24),(79.14,88.64)],
      "VDD":[(116.36,125.86),(128.76,139.01),(140.61,150.86),(154.14,164.39),(165.99,176.24),(179.14,188.64)]}
ids={}
for net,fs in fing.items():
    s=set()
    for y0,y1 in fs:
        n=l2n.probe_net(L["M2"],pya.Point(um(0.5),um((y0+y1)/2)))
        s.add(n.cluster_id if n else None)
    ids[net]=s; print(net,"finger nets:",s)
print("RESULT:", "SHORT VDD-VSS" if ids["VDD"]&ids["VSS"] else "VDD and VSS are separate metal nets", "| fingers unified:", all(len(s)==1 and None not in s for s in ids.values()))
# every SRAM supply tab reached? probe one Metal3 point per macro edge is covered by LVS; report net sizes
