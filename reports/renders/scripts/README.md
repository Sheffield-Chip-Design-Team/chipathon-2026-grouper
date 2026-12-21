# Layout renders for the top-level README

- `render.py` (KLayout): `QT_QPA_PLATFORM=offscreen klayout -z -r render.py -rd gds=<gds> -rd out=<png> -rd w=2400 -rd h=2400`;
  add `-rd only=COMP,M1` (or `M2` … `M5`) for one layer, 1800 × 1800.
- `pdnplot.py` (matplotlib): `python3 pdnplot.py <def> <prefix>` writes `<prefix>_overview.png` and `<prefix>_zoom.png`
  from the DEF's VDD/VSS special nets. The SRAM edge-strap positions (`NEW`) and the zoom boxes are those of the
  ACE layout's power network, the same in signoff7 and rh4c.
