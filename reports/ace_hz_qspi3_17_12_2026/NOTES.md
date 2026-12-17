# ace_hz_qspi3: sign-off with the SPI master HREADYOUT fix (17 Dec 2026)

Supersedes `ace_hz_qspi2_signoff` (`reports/ace_hz_qspi2_17_12_2026/`), whose
RTL still had the SPI master's combinational `HWDATA` -> `HREADYOUT` path.

Inputs: `work/qspi-tapeout` at `4126026` (SPI master fix `bfa680e`, config
commits `fff4b3d`, `05d3627`, `1080579`, `4126026`), `config_ace_hz.yaml`,
LibreLane 3.1.0rc1 and OpenROAD 26Q4 from `~/Documents/EDAs`, run locally with
the kit in `build/pnr_qspi3/` (copy of `build/pnr_qspi2/`, tag renamed).

## Getting a base that routes

| try | config | result |
|---|---|---|
| 1 | density 62, CTS 12 sinks / 40 um, `CTS_MAX_CAP 0.2` | CTS added 114 clock buffers (771 vs 657); post-GRT repair failed legalisation, DPL-0033 at 86.5 % |
| 2 | density 65, CTS back to 20 / 60 um | DPL-0033, 7 overlaps at 86.2 % |
| 3 | density 68 (qspi2 settings) | same placement as try 2, same 7 overlaps |
| 4 | density 68, `GRT_DESIGN_REPAIR_MAX_{SLEW,CAP}_PCT` 30 -> 25 | routed, full flow exit 0 |

- **Density has no effect on this die.** Global placement raises 62, 65 and 68
  alike to a uniform 0.72 (GPL-0302, "too low for the available free area");
  HPWL is identical to the digit in tries 1-3. The config is back at 68.
- The SPI-fix netlist lands just past what post-GRT repair at a 30 % margin can
  legalise (369 buffers fitted on qspi2 at 86.1 %; 355 did not at 86.2 %). At
  25 % repair finds 329 slew / 184 cap nets instead of 756 / 421 and inserts 110
  buffers. `scripts/margin_sweep.sh` steps 25 -> 22 -> 20 and stops at the first
  that routes; 25 did.

Base `ace_hz_qspi3`: route DRC 0 (qspi2: 14), Magic/KLayout DRC, LVS, antenna,
XOR 0, max_ss setup -4.24 ns (qspi2 -5.68), hold clean, IR drop step passed
(qspi2 stopped there on PSM-0069), utilisation 0.856.

## ECO chain

`chain_local.sh` with the qspi2 stage-2 settings (`BASE_SS_WS=-4.247`, full
diamond legaliser, no slew/cap margin).

1. rip: 10 nets, route DRC 0.
2. Timing ECO, one round (424 upsizes, 7 hold buffers): extracted max_ss setup
   -4.25 -> +6.73 ns, route DRC 0.
3. Antenna ECO 2 stopped: one pin (`wire1555/I`) had no filler slot within the
   default 25 um. Rerun from this stage with `ECO_MAX_DIST_UM=40`
   (`SKIP_RIP=1 SKIP_TECO=1`): 22 diodes, clean.
4. Slew ECO, then antenna ECO 3 left one pin after three rounds:
   `u_interconnect._0857_/I` (buf_1) on `net731`, Metal3 side-area ratio 586
   against 400. Diodes cannot fix it: Metal3's limit is
   `ANTENNADIFFSIDEAREARATIO 400`, the with-diode limit. Tried and rejected:
   - plain rip and reroute: same route, same 586;
   - upsize to buf_2 in place (gate 0.4985 -> 1.102 um^2, ratio ~265): its Z pin
     lands under the x = 381.08 Metal2 stripe (DPL-0010);
   - move the buf_2 (`scripts/up0857.tcl`): nearest stripe-clear gap is 235 um
     away, which lengthens the same wire.

   Fixed with `scripts/rip_jump.tcl` (`rip.tcl` plus
   `repair_antennas -jumper_only -ratio_margin 20` on the global route of the
   ripped nets): antenna 0, route DRC 0 over the whole layout. `rip.tcl` also
   removed two flow diodes beside a stripe column and rerouted their nets, as it
   does for every run.
5. `chain_tail.sh` from that layout: RCX STA, LibreLane sign-off, PDN bridges,
   KLayout full deck.

## Sign-off `ace_hz_qspi3_signoff`

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+6.70** | +26.56 | +27.92 |
| hold worst slack (ns) | +1.64 | +0.67 | **+0.25** |

| check | ace_hz_qspi3_signoff | ace_hz_qspi2_signoff |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| route DRC | 0 | 0 (after the notch patch) |
| Magic / KLayout DRC | 0 / 0 | 0 / 0 |
| LVS | 0 | 0 |
| antenna | 0 | 0 |
| KLayout full deck, bridged GDS | 0 | 0 |
| disconnected pins | 2 (known) | 2 |
| IR drop worst | 0.44 mV | - |
| max slew / max cap (max_ss) | **68** / 214 | 97 / 230 |
| utilisation | 0.862 | 0.867 |

The two Metal2 notch DRCs at the PDRV0 pins that qspi2 needed
`patch_notch.tcl` for did not appear. Slew/cap stay under the 14 Dec waiver
(#49, closed as waived); of the extracted max_ss cap items, 136 are data nets.

## Timing derate

Tim's `pd/flow-improvements-2026-12-17` corrects
`set_timing_derate [expr 1+[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]` in
`grouper_chip_core.sdc` to float division. In this flow LibreLane passes the
value as `5.0`, so the derate already applies: sign-off STA logs "Setting
timing derate to: 5.0%" and the written SDC carries 0.95 / 1.05. The fix only
matters if the value is ever given as an integer. Effect on this layout
(`scripts/derate_sta.sh`, extracted, after the slew ECO):

| corner | setup, derate 0 | setup, 5 % | hold, derate 0 | hold, 5 % |
|---|---|---|---|---|
| max_ss | +11.74 | +6.77 | +2.35 | +1.65 |
| nom_tt | +24.20 | +23.92 | +1.03 | +0.67 |
| min_ff | +26.55 | +26.39 | +0.47 | +0.25 |

## Outputs

- Sign-off run: `build/pnr_qspi3/signoff-ace_hz_qspi3_signoff/grouper/librelane/classic/runs/ace_hz_qspi3_signoff/final`
- Bridged GDS: `build/pnr_qspi3/out/bridges/grouper_soc_chip_core.gds`

Still to do on this layout: LEC of the netlist against the RTL, firmware GLS
(with `qspi_mem`, `qspi_xip`, `psram_boot`), physical checks as for `hzfix`.
