# Fab DRC on A12: LU.4c_LV in the SRAM macro (17 Dec 2026) — fixed, confirmed by the fab on 24 Dec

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

## Follow-up (18 Dec 2026): why the existing tap does not count

Checked with KLayout on the macro GDS (`scripts in scratchpad/lu`, not committed):

- The flagged well (cell 0.97,15.935 - 43.64,27.47) has four N+ taps, all on **VDD through metal
  alone** (traced M1-M4 without counting transistor diffusion): three column taps (x 2.24, 8.16,
  14.08; 19 contacts each) and the horizontal strip (20.175,21.505 - 43.14,22.065; 24 contacts).
- Euclidean distance from the start of each flagged edge to the strip is 2.3-5.0 um, so by the rule
  as written (15 um) nothing should be flagged. The column tap at x 14.6 is 18.4-18.8 um away.
- The flagged region does not match a 15 um radius from any tap: it starts ~18.4-18.8 um right of
  the x 14.6 column tap. The fab deck's tap definition is not in the open PDK (the design-manual
  table `55_Latch-up_152.csv` gives only the distances; no LU rules in the open KLayout deck), so
  the reason it rejects the strip cannot be reproduced locally.
- No other project in the result database has cells of this macro (only A12), so there is no
  second data point.

Conclusion: the layout has a contacted VDD tap within ~5 um of every flagged PMOS edge; the marker
looks like a deck tap-recognition issue rather than a real latch-up exposure, but only the
organisers (who hold the deck) can confirm. A blind macro patch cannot be checked here.

## Other participants using the macro (18 Dec 2026)

- Fab DRC results are posted for dies 05 (#210), 06 (#211), 07 (#212) and 08 (#213, ours) only.
  On those dies, A12 is the only design with `gf180mcu_ocd_ip_sram`, and the only one with
  markers in `ypredec1`. The other latch-up hits (B26 LU.3/4_MV, B11 LU.3/4_MV, A01 LU.4a_LV,
  B08 LU.4c_LV) are in those teams' own layouts.
- A09 (die 01, #200, Amoryzen/ASIC-BNN-Accelerator-for-KWS) instantiates the same
  `sram1024x8m8wm1` macro. Die 01's fab results are not posted yet; with an identical macro it
  should get the same 14-per-instance markers.
- Other repos using the macro (SlugTPU, core-v-mcu-wafer-space, DeadHorse_MCU, microTheia,
  ws02-tinyQV, ...) are wafer.space MPW projects, not Chipathon slots; no fab DRC results for
  them are public.

## KLayout checks (18 Dec 2026)

- No latch-up rules exist in any open deck: not in `./gf180mcu` or `~/Documents/EDAs/pdks/gf180mcuD`
  (ciel/volare versions included), nor in google/fossi gf180mcu-pdk, wafer-space/gf180mcu,
  open_pdks, mpw_precheck or d-m-bailey/extra_be_checks. The LU.* rules are only in GF's Calibre
  deck (the 2025 Chipathon summaries show it running LU.1a..LU.4c).
- Full open deck (`EDAs/pdks/gf180mcuD` `gf180mcu.drc`, `decks=all`, 177 rule sets: FEOL, BEOL,
  antenna, density, ...): macro and `final/gds` clean apart from metal coverage M4.4/M5.4/MT.3
  (die level) and 4x DCF.1a on the core's south edge, both met by fill (#58).
- `scripts/lu4_manual.drc`: LU.4a/b/c as worded in the design manual (tap = contacted N+ in
  NWELL). Flat run: **0** on the macro and **0** on `final/gds`. Sanity run with a 1 um limit
  flags 163,775 edges (1,068 in `ypredec1`), so the check does fire.
- So under the published rule there is no violation; the fab result depends on how GF's deck
  recognises a tap, which cannot be reproduced locally.

## Guard-ring / power-hookup suggestion checked (18 Dec 2026)

Suggestion under review: surround each SRAM with a VDD/VSS guard ring (or tap/endcap ring) and make
sure the macro's VDD/VSS pins reach the top-level grid so the internal taps count as tied.

- Power hookup: `scripts/chip_tap_trace.py` extracts `final/gds` (M1-MetalTop with top-level
  labels) and probes the Y pre-decoder's strip and column taps in all eight macro instances:
  every one is on the chip-level **VDD** net. Sign-off power grid check is 0 on both nets, and
  bridged-GDS LVS matches. So the taps are electrically tied at chip level; this is not why the
  fab flags them.
- Ring around the macro: the SRAM has its own continuous VSS guard diffusion (Codex review:
  26,613 guard contacts on VSS). Outside it, the core has 1,356 endcaps and 7,572 filltie cells;
  the macros keep a 10 um placement and PDN halo.
- A perimeter ring cannot clear LU.4c here even in principle: LU.4 counts taps of **the same
  N-well**, and the flagged N-well (macro coords x 102.8-145.5, y 33.4-44.9) is enclosed by the
  macro, 33-39 um inside its boundary. A ring outside the macro is a different well and >15 um
  away. Only a tap inside that N-well (i.e. a macro edit) or a deck/waiver decision changes
  the result.
- Note: our macro is `gf180mcu_ocd_ip_sram` (RTimothyEdwards), not `gf180mcu_fd_ip_sram`.

## Which A12 layout the fab checked (v8-6 bundle, 18 Dec 2026)

Downloaded the organisers' v8-6 layout data (Google Drive id 1RsjkwJ4omEtetyBFCPetWr9yrXzF282W,
linked from #213; 5.7 MB xz -> `SSCS_2026_08` GDS, 73.6 MB) and XORed cell `A12_grouper_soc_chip_core`
(COMP, poly, contact, M1-M5, vias) against every `final/gds` exported since mid-November:

| our export | differs from v8-6 A12? |
|---|---|
| ace-lite job 9735, GF180_ICG (`6a59a52`, 9 Dec, picorv32 GROUPER_LITE) | **identical** |
| ace_hz_int_signoff (`22a1d34`, 15 Dec) | differs on every layer |
| ace_hz_hzfix_signoff (`4431a18`, origin/main) | differs on every layer |
| ace_hz_qspi4_signoff (`55aa083`, this branch) | differs on every layer |

- So the fab DRC ran on our **9 Dec picorv32 lite build**, not on the Hazard3 layout now on `main`.
  The organisers have not yet re-pulled A12 since `main` moved to hzfix on 15 Dec.
- The SRAM macro and `ypredec1_3v1024x8m81` in v8-6 are identical to those in hzfix and qspi4, so
  the 14 LU.4c_LV edges carry over to whichever layout is integrated next.

## v8-9 fab run (22 Dec 2026)

Sources: marker file `SSCS_2026_08.v8-9.gf.lyrdb.gz` (sscs-ose/sscs-chipathon-2026#213, comment 7889819561, run dated
18 Dec 23:47 UTC) and the die `SSCS_2026_08.v8-9.gds.xz` from the organisers' Drive folder (file id
1oHYI_YeDDwdy7DH0Fl4TJBDhlgpEj1qV, 6.5 MB). Nothing has been posted.

- 293 errors on the die. `LU.4c_LV` (14) is the only rule with markers in A12.
- **Location** (`scripts/die_markers.py`): all 14 edges are at die x 709.4-719.2, y 1456.3-1466.9 um. A12's core is at
  (350, 965)-(1970, 2585). The only design cells there are A12's SRAM cells, in the bottom-row macro nearest the west
  edge, and all 14 edges lie on PMOS diffusion in an N-well. In `ypredec1` coordinates they are the edges v8-6 flagged.
- **Layout** (`scripts/cell_xor.py`): `A12_grouper_soc_chip_core` is identical to `ace_hz_qspi4_signoff` (`55aa083`). It
  differs from lite (`6a59a52`), int (`22a1d34`), hzfix (`4431a18`), irqspis (`f3f887f`) and signoff7 (`61c4701`).
  v8-8's Metal2 and Metal5 match hzfix.
- **SRAM macro:** identical to the submodule before the fix (`d41c744`). The fixed macro (`d112027`) differs only in
  NWELL, 62.6 um2 at macro x 122.0-145.1, y 37.0-41.3, which is inside the flagged well.
- **Timing (UTC):** `main` got qspi4 on 18 Dec 17:45; the fix was committed at 21:42 (`5776bc1`); the organisers ran at
  23:47; `main` got signoff7, with the fix, on 19 Dec 17:31.

So v8-9 does not test the fix. The macros in signoff7 and `ace_hz_rh4c` are identical to the fixed one, and the next
fab run on either will be the first check of it.

Not explained: v8-6 reported the markers in the shared cell (all eight macros), v8-9 flat on one macro only, although
all eight are the same cell.

## v8-10 fab run (24 Dec 2026)

Sources: sscs-ose/sscs-chipathon-2026#213, comment 8021045279 ("No fab drc errors on version 8-10"), and the die
`SSCS_2026_08.v8-10.gds.xz` it links (Drive file id 1ljy2WUyugdkymTbZxvcSBZOA4US8cUHx, 7.0 MB, dated 22 Dec 11:07 UTC,
SHA-256 `03011e825cf7dd76…`).

- **Result:** no errors on the die, so the 14 `LU.4c_LV` edges are gone.
- **Layout:** `A12_grouper_soc_chip_core` matches `ace_hz_em_signoff7` (`61c4701`) on every drawn layer and in all text. The
  only difference is 250 Metal2 pin shapes on 36/10, which are absent. It differs from `ace_hz_rh4c` on 23 layers.
- **Additions:** no metal resistors in A12, and no chip-level drawing over it other than the generated fill.
- **SRAM macro:** identical to the fixed macro in signoff7 and rh4c. rh4c places all eight in the same positions.

The fix is confirmed. The fab DRC has not run on `ace_hz_rh4c`; the request to use it is comment 8033710552.
