# ace_hz_qspi4: re-harden with the SPI master fixes (17 Dec 2026)

Supersedes `ace_hz_qspi3_signoff` (`reports/ace_hz_qspi3_17_12_2026/`). RTL: `work/qspi-tapeout`
at `fe67ecb`, which adds the SPI master fixes SPIM-ISSUE-025 and 034–041 (issues #60–#68) to qspi3's
RTL. Kit: `build/pnr_qspi4/` (a copy of the qspi3 kit with the tag renamed). LibreLane 3.1.0rc1, local.

## Base run `ace_hz_qspi4`

`config_ace_hz.yaml` unchanged from qspi3 (density 68, post-GRT repair margin 25 %).

- Post-GRT repair: 331 slew / 180 cap nets, 105 buffers, legalised first time.
- Route DRC 16 (deferred); the flow stopped at `OpenROAD.IRDropReport` on PSM-0069 (VDD
  connectivity), as qspi2's base did. Neither carries into the sign-off: the chain rips the DRC nets,
  and the sign-off run has the PDN bridges.
- Extracted max_ss setup −3.31 ns (TNS −23.8, 23 endpoints); qspi3's base was −4.25 ns. Hold clean.

## ECO chain

`chain_local.sh` with the qspi3 settings (`BASE_SS_WS=-3.310`, full diamond legaliser, no slew/cap
margin).

1. Rip: route DRC 16 -> 1.
2. Timing ECO, one round: max_ss setup −3.31 -> +7.86 ns, hold clean in all corners.
3. Antenna ECO 2: antenna 0 (exit 4 only for the one route DRC left).
4. Slew ECO: stopped on `missing u_grouper_soc_top.gen_gpio_sync[6].u_gpio_sync._1_`. `upsize.tcl`
   writes instance names unescaped; the database holds `gen_gpio_sync\[6\]`. qspi3 never resized one
   of those flops. `apply.tcl`/`apply2.tcl` now retry with brackets escaped (`scripts/`). Rerun with
   `SKIP_RIP=1 SKIP_TECO=1`: 54 resized, 5 buffered.
5. Antenna ECO 3: antenna 0; route DRC 1 left, a Metal2 spacing error on `gpio_10_PU` at
   (98.66–98.99, 1618.82–1619.00) um.
6. That error is the same-net notch qspi2 had at its PDRV0 pins: the router jogs up into the
   north-edge pin, leaving 0.18 um (< 0.28) under the pin. A rip and reroute (`rip.tcl`) made the same
   jog. `patch_notch.tcl` (`P_NETS="gpio_10_PU 197690 3237360"`) adds a Metal2 rect the pin's width
   from the jog to the pin. As on qspi2, the pre-patch route-DRC report (1) is passed to sign-off;
   Magic and KLayout judge the patched layout.
7. `chain_tail.sh`: RCX STA, LibreLane sign-off `ace_hz_qspi4_signoff`, PDN bridges, KLayout deck.

## Sign-off `ace_hz_qspi4_signoff` (exported to `final/`)

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+7.38** | +26.37 | +27.81 |
| hold worst slack (ns) | +1.83 | +0.75 | **+0.31** |

| check | ace_hz_qspi4_signoff | ace_hz_qspi3_signoff |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| route DRC | 1 (pre-patch report, see 6) | 0 |
| Magic DRC, KLayout DRC, LVS, antenna, XOR, power grid | 0 | 0 |
| KLayout full deck, bridged GDS | 0 (density items of #58 aside) | 0 |
| max slew / max cap (max_ss) | 163 / 246 | 68 / 214 |
| disconnected pins | 2 (known) | 2 |
| utilisation | 0.861 | 0.862 |
| instances | 65 863 | 65 736 |

LibreLane exits 2 only for the deferred route-DRC count of the pre-patch report.

## Slew/cap: the DRV pass did not help

`drvfix.tcl` on sign-off parasitics wanted 48 resizes and 165 buffers (49 slew nets, 246 cap nets).

| try | legaliser | result |
|---|---|---|
| all 213 changes (`drv_pass.sh`) | incremental diamond | DPL-0036 on a CTS buffer |
| 49 slew changes (`drv_pass3.sh`) | incremental diamond | DPL-0036 on three QSPI cells |
| 49 slew changes (`drv_pass4.sh`) | full diamond | legalised; full reroute to DRC 0; sign-off `ace_hz_qspi4_signoff2` clean, exit 0 |

The full legaliser re-placed every cell, and the reroute made slew worse:

| max_ss | signoff | signoff2 |
|---|---|---|
| slew violations | 163 | 264 |
| … over the 3 ns limit by > 0.5 ns | **21** | 108 |
| … by > 1 ns | **11** | 48 |
| worst slew slack | −2.48 ns | −2.06 ns |
| cap violations (31 over by > 0.1 pF in both; worst −0.59 pF on `clkbuf_leaf_13` in both) | 246 | 257 |
| setup / hold max_ss, hold min_ff | +7.38 / +1.83, +0.31 | +7.30 / +1.83, +0.31 |

`ace_hz_qspi4_signoff` is kept. Slew/cap remain under the #49 waiver, but the count is above qspi3's.

## Exported

- Sign-off run: `build/pnr_qspi4/signoff-ace_hz_qspi4_signoff/grouper/librelane/classic/runs/ace_hz_qspi4_signoff/final`
- Bridged GDS: `build/pnr_qspi4/out/bridges/grouper_soc_chip_core.gds` (sha256 `a8f29ca49541ccb8…`)
- ROM image md5 `5c4d4f24…` (the committed mask ROM).

## LEC

`hw/pd/lec/run_lec.sh` with `SYN_DIR` = the base run's synthesis (`ace_hz_qspi4_syn/06-yosys-synthesis`,
the same `pnr_slim.sh` synthesis of `fe67ecb` an `eqsyn` run would make): `final/nl` == synthesis
(3248 state elements, 72 clock gates paired), synthesis == independent RTL reference. **LEC PASS.**
Run with the EDAs yosys; oss-cad-suite's yosys with this slang plugin drops every module at
`hierarchy` ("Module `grouper_soc_chip_core' not found").

## Gate-level simulation

In progress at the time of this commit (`build/gls_qspi4/run_all.sh`, eight runs in parallel on `final/nl`, zero delay): boot and JTAG with random flop init, and 19 `sw/tests` images in six groups. The boot run had reached the ROM greeting and every firmware group had loaded its image over JTAG. Results follow in a later commit.
