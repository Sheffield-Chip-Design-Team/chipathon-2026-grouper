# Layout renders for the top-level README

- `render.py` (KLayout): `QT_QPA_PLATFORM=offscreen klayout -z -r render.py -rd gds=<gds> -rd out=<png> -rd w=2400 -rd h=2400`;
  add `-rd only=COMP,M1` (or `M2` … `M5`) for one layer, 1800 × 1800. `rh4c/vias.png` is
  `-rd only=V1,V2,V3,V4,V5 -rd grow=0.35`: `grow` widens the drawn shapes, because KLayout drops vias smaller than a pixel.
  The Grouper logo in the corner of the seven `rh4c/` layer images was added afterwards; `render.py` does not draw it.
- `pdnplot.py` (matplotlib): `python3 pdnplot.py <def> <prefix>` writes `<prefix>_overview.png` and `<prefix>_zoom.png`
  from the DEF's VDD/VSS special nets. The SRAM edge-strap positions (`NEW`) and the zoom boxes are those of the
  ACE layout's power network, the same in signoff7 and rh4c.
- `diff_render.py` (KLayout): XOR of one layer group between two GDS files, drawn grey (in both), green (new only)
  and magenta (old only); prints the areas. `-rd grow=<um>` widens only the drawn differences.
- `power_diff.py` (matplotlib): `python3 power_diff.py <new.def> <old.def> <png>` compares the VDD/VSS wires, vias
  and supply pins of two DEFs.

`reports/renders/rh4c_vs_main/` ([results](../rh4c_vs_main/README.md)) is rh4c (`final/`) against the layout it replaced on `main` (signoff7, GDS `1861aff2…`): layers
`22/0,34/0`, `36/0`, `42/0`, `46/0`, `81/0` (grow 2) and `35,38,40,41,82/0` (grow 1.5).
