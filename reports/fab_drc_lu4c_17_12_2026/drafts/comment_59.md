Checked the LU.4c_LV markers from the fab's v8-6 DRC (posted on sscs-ose/sscs-chipathon-2026#213, 16 Dec).

- **v8-6 has our old layout.** Its A12 is our 9 Dec ace-lite build (job 9735, picorv32 GROUPER_LITE), not the Hazard3 layout now on `main`. The organisers haven't re-pulled A12 since.
- **The edges will come back.** All 14 are inside the SRAM macro's `ypredec1_3v1024x8m81` cell. The macro is identical in v8-6, `main` (hzfix) and PR #74 (qspi4).
- **The N-well is tapped.** Three column taps and a horizontal tap strip 2.3–5 µm from every flagged edge, all on VDD through metal and on chip VDD in all 8 instances. The fab deck seems not to count the strip. The open KLayout deck has no latch-up rules; a manual LU.4a/b/c check gives 0 on the macro and on the full chip.
- **A guard ring won't fix it.** LU.4 needs a tap in the same N-well, and that well sits 33–39 µm inside the macro.

Image: `ypredec1` with the fab markers in magenta and the N-taps in blue.

<!-- drag reports/renders/ypredec1_lu4c.png here -->

Next: ask the organisers which tap their deck expects, or whether it can be waived. Details in `reports/fab_drc_lu4c_17_12_2026/NOTES.md`.
