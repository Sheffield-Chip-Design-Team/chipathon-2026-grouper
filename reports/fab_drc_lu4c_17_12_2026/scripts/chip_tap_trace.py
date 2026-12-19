import pya, math
GDS="/Users/el1mre/Documents/Grouper/build/wt/qspi-int/final/gds/grouper_soc_chip_core.gds"
ly=pya.Layout(); ly.read(GDS); top=ly.top_cell(); u=ly.dbu
mac=ly.cell("gf180mcu_ocd_ip_sram__sram1024x8m8wm1"); yp=ly.cell("ypredec1_3v1024x8m81")
# ypredec1 transform inside macro
ty=None
it0=mac.begin_instances_rec()
while not it0.at_end():
    if it0.inst_cell().cell_index()==yp.cell_index(): ty=it0.trans()*it0.inst_trans(); break
    it0.next()
print("ypredec1 in macro:",ty)
tm=[]
it=top.begin_instances_rec()
while not it.at_end():
    if it.inst_cell().cell_index()==mac.cell_index(): tm.append((it.trans()*it.inst_trans()))
    it.next()
print(len(tm),"macro instances")
l2n=pya.LayoutToNetlist(pya.RecursiveShapeIterator(ly,top,[]))
def L(n,d=0): return l2n.make_layer(ly.layer(n,d),f"l{n}_{d}")
def T(n,d): return l2n.make_text_layer(ly.layer(n,d),f"t{n}_{d}")
nwell=L(21); comp=L(22); poly=L(30); nplus=L(32); pplus=L(31); cont=L(33)
m1=L(34); v1=L(35); m2=L(36); v2=L(38); m3=L(42); v3=L(40); m4=L(46); v4=L(41); m5=L(81); vt=L(82); mt=L(53)
labs=[T(34,10),T(36,10),T(42,10),T(46,10),T(81,10),T(53,10)]
diff=comp-poly
ntap=diff&nplus&nwell; ptap=(diff&pplus)-nwell
l2n.register(ntap,"ntap"); l2n.register(ptap,"ptap")
for a in (ntap,ptap,cont,m1,v1,m2,v2,m3,v3,m4,v4,m5,vt,mt): l2n.connect(a)
l2n.connect(cont,ntap); l2n.connect(cont,ptap); l2n.connect(cont,m1)
for a,b in ((m1,v1),(v1,m2),(m2,v2),(v2,m3),(m3,v3),(v3,m4),(m4,v4),(v4,m5),(m5,vt),(vt,mt)): l2n.connect(a,b)
for t,m in zip(labs,(m1,m2,m3,m4,m5,mt)): l2n.connect(m,t)
l2n.extract_netlist()
def probe(layer,tr,x,y):
    q=tr*pya.Point(round(x/u),round(y/u))
    n=l2n.probe_net(layer,pya.DPoint(q.x*u,q.y*u)); return n.expanded_name() if n else None
nets=set()
for k,tm_ in enumerate(tm):
    full=pya.ICplxTrans(tm_)*pya.ICplxTrans(ty)
    s_=probe(ntap,full,30.0,21.78); c=probe(ntap,full,14.3,21.0)
    q=full*pya.Point(round(38/u),round(22/u))
    print(f"sram[{k}] ypredec1 strip -> {s_}; column tap -> {c}; flagged PMOS near chip ({q.x*u:.1f},{q.y*u:.1f})")
