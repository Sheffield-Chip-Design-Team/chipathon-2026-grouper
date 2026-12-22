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
for (l,d),col,name in LAYERS:
    li=ly.find_layer(l,d)
    if li is None: continue
    lp=pya.LayerPropertiesNode(); lp.source=f"{l}/{d}@1"; lp.name=name
    lp.fill_color=col; lp.frame_color=col; lp.dither_pattern=0 if name!="COMP" else 1
    lp.transparent=False; lp.visible=True; lp.width=0
    lv.insert_layer(lv.end_layers(),lp)
lv.zoom_fit()
lv.save_image(out,W,H)
print("saved",out)
