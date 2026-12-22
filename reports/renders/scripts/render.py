import pya
gds=globals().get("gds"); out=globals().get("out"); W=int(globals().get("w","2400")); H=int(globals().get("h","2400"))
mode=globals().get("mode","full")
LAYERS=[((22,0),0x808080,"COMP"),((34,0),0x9a9a9a,"M1"),((36,0),0xff8c00,"M2"),((42,0),0xe02020,"M3"),
        ((46,0),0x9b30ff,"M4"),((81,0),0x00c8e6,"M5"),((53,0),0xffd700,"MT"),
        ((35,0),0xffffff,"V1"),((38,0),0xffffff,"V2"),((40,0),0xffffff,"V3"),((41,0),0xffffff,"V4"),((82,0),0xffffff,"V5")]
only=globals().get("only","")
if only: LAYERS=[l for l in LAYERS if l[2] in only.split(",")]
if mode=="nomt": LAYERS=[l for l in LAYERS if l[2] not in ("MT","V5","M5","V4")]
lv=pya.LayoutView()
lv.set_config("background-color","#101014"); lv.set_config("grid-visible","false"); lv.set_config("text-visible","false")
lv.load_layout(gds,True); lv.max_hier()
ly=lv.active_cellview().layout()
lv.clear_layers()
# grow=<um> per side: widen the drawn shapes, for vias smaller than a pixel (the areas printed are the real ones)
grow=float(globals().get("grow","0")); GROWN={}
if grow:
    top=ly.top_cell(); regs=[]
    for (l,d),_,name in LAYERS:
        li=ly.find_layer(l,d)
        if li is None: continue
        r=pya.Region(top.begin_shapes_rec(li)).merged()
        print(name,"shapes",r.count(),"area um2",round(r.area()*ly.dbu**2)); regs.append(((l,d),r.sized(round(grow/ly.dbu)).merged()))
    for (l,d),r in regs:
        GROWN[(l,d)]=(l,d+1000); top.shapes(ly.layer(l,d+1000)).insert(r)
for (l,d),col,name in LAYERS:
    li=ly.find_layer(l,d)
    if li is None: continue
    lp=pya.LayerPropertiesNode(); lp.source="%d/%d@1"%GROWN.get((l,d),(l,d)); lp.name=name
    lp.fill_color=col; lp.frame_color=col; lp.dither_pattern=0 if name!="COMP" else 1
    lp.transparent=False; lp.visible=True; lp.width=0
    lv.insert_layer(lv.end_layers(),lp)
lv.zoom_fit()
lv.save_image(out,W,H)
print("saved",out)
