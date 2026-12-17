# EM: west supply entry carries 1.3–1.6× the Metal4 DC limit

**Layout:** `ace_hz_hzfix_signoff` (`final/gds`, bridged). Found 2026-12-16;
`reports/gls_physical_bringup_16_12_2026/REPORT.md` section 2.3.

## What

The ACE padframe delivers VDD and VSS as six Metal2 fingers per net on our west edge, x 0–1 µm
(VSS y 16–89 µm, VDD y 116–189 µm). `build_ace_pdn_bridges.py` bridges them onto the 5 µm Metal4 core
ring. All chip current then leaves the finger zone along that ring segment. Its DC limit is
0.67 mA/µm × 5 µm = 3.35 mA.

`hw/pd/checks/em_entry.py` (1-D ring model, fingers from `A12_ACE.def`):

| Chip current | Worst ring branch, VDD | Worst ring branch, VSS |
|---|---|---|
| 7.5 mA (tt, default activity) | 5.03 mA (1.50×) | 4.42 mA (1.32×) |
| 8.0 mA (ff 3.6 V, default activity) | 5.36 mA (1.60×) | 4.72 mA (1.41×) |
| 17.9 mA (ff 3.6 V, every net 0.5 activity) | 11.99 mA (3.58×) | 10.55 mA (3.15×) |

Even split evenly, 7.5 mA is 3.75 mA per branch, over the limit. The via stacks (752 via2 and 752 via3 cuts
per net) and the strap junctions (72 via4 cuts each) are well within limits. So is the internal grid:
PDNSim gives 2.1 mV worst IR drop and a 0.87 mA worst strap.

## Risk

This is a formal DC EM violation; DRC and LVS do not catch it. The techlef does not say what lifetime and
temperature the limit assumes. EM lifetime falls steeply with temperature and current density, so for
room-temperature bench bring-up the practical risk is small. It is not a lifetime guarantee.

## Options

1. **Waive it** for this shuttle, with the numbers above on record.
2. **Metal5 stripes over the ring** (5 µm, via4 to the ring along the whole length). The 2-D study
   `hw/pd/checks/em_entry_fix.py` says this is not enough by itself. At 7.5 mA VDD drops to 0.67×, but VSS
   stays at 1.06×. The VSS hotspot is the ring corner below the fingers (y ≈ 9 µm), which a stripe cannot
   reach past the VDD Metal5 ring at y 8.68–13.68.
3. **Widen the west Metal4 ring** (both nets), or combine with option 2. Either way the core ring moves, so
   it means a floorplan/PDN change, a PnR/ECO rerun and a full re-sign-off (DRC, LVS, STA, LEC, GLS).

## Decision needed

Waive or fix before submission.
