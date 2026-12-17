# Fab DRC on A12: LU.4c_LV in the SRAM macro (17 Dec 2026) — parked

Source: organisers' fab DRC on layout data v8-6, sscs-ose/sscs-chipathon-2026#213
(comment 7781326815, marker file `SSCS_2026_08.gf.lyrdb.gz`). Nothing has been posted.

- A12 has one rule, `LU.4c_LV`: 14 marker edges, all in cell `ypredec1_3v1024x8m81`
  (the Y pre-decoder of `gf180mcu_ocd_ip_sram__sram1024x8m8wm1`), so in all eight macros.
  None in our own cells. The rule is in the fab deck only, not the open KLayout deck.
- Rule (google/gf180mcu-pdk `docs/physical_verification/design_manual/tables_clear/55_Latch-up_152.csv`):
  LU.4 c, LV: where, within 50 um, NWELL to (NCOMP outside NWELL) space is < 1.0 um, every point
  on the boundary of PCOMP inside the NWELL must be within 15 um of an NWELL tap (a: 50, b: 30).
- Markers: the PMOS diffusions at cell x 33-42.8 um, y 16.5-19.2 and 24.35-27.04 um. The NWELL
  (cell 0.97,15.935 - 43.64,27.47) has column taps at x 2.2-14.6 um and an N+ strip
  (20.175,21.505 - 43.14,22.065, 24 contacts) between the PMOS rows. The strip's contacts land on
  M1 islands that run onto the PMOS diffusions; the fab evidently does not count it as a tap (the
  marker boundary is a ~30 um circle around the left-hand column taps). Inferred, not confirmed.
- Upstream RTimothyEdwards/gf180mcu_ocd_ip_sram has no fix or report.
- Others: A01 (#211) fixed LU.4a in its own layout with a second VDD-strapped tap
  (Zachnad0/AUS-NZ-Track-A-RFIC-Workspace a41356e). B08 (#211) has LU.4c in its own analog
  layout; it uses no SRAM macro.
- Options: ask on #213 and report upstream (recommended), or patch a VDD tap near cell
  x ~43 um inside the macro (re-run macro DRC/LVS; LEF unchanged).
