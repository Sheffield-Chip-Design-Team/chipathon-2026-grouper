# ace_hz_irqspis: seven interrupts and the SPI slave (18 Dec 2026)

RTL: `work/irq-spis` (`hw/rtl` as of `8743616`), on top of kingmohd's `ace_hz_qspi4_signoff`
(`fe67ecb`). New: every peripheral interrupt wired to Hazard3 (7 lines, fixed order, all off at reset),
GPIO edge interrupts on pads 16-19, and the register SPI slave (`docs/blocks/spi_s/`).
Run on the cluster: LibreLane 3.1.0.dev3, OpenROAD 26Q4-407 (qspi4 used 3.1.0rc1, locally).

## Sign-off `ace_hz_irqspis_signoff` (exported to `final/`)

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+0.89** | +26.64 | +27.99 |
| hold worst slack (ns) | +1.62 | +0.68 | **+0.28** |

| check | ace_hz_irqspis_signoff | ace_hz_qspi4_signoff |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| max_ss setup slack (ns) | **+0.89** | +7.38 |
| route DRC | 0 | 1 (pre-patch report) |
| Magic DRC, KLayout DRC, LVS, antenna, XOR, power grid | 0 | 0 |
| KLayout full deck, bridged GDS | M4.4, M5.4, MT.3: 1 each (density, #58) | same items |
| max slew / max cap violations | **875 / 303** | 163 / 246 |
| disconnected pins | 2 (known) | 2 |
| utilisation (core / standard cells) | 0.873 / 0.749 | 0.861 |
| instances | 68 508 | 65 863 |

**Two things are weaker than qspi4:** the max_ss setup margin is thin, and the slew count is five
times higher. Both need accepting (slew/cap under the #49 waiver) before this replaces qspi4.

Bridged GDS sha256 `0565ab00d446da24…`. Mask ROM unchanged (`check_mask_rom.sh`).

LEC (job 10801): `final/nl` equals the base run's synthesis netlist, 3314 flops and macros paired; the one unpaired
flop (`fetch_addr[0]`) is proved constant 0.

Checks on the exported files (`scripts/check.sh`): netgen LVS of the bridged GDS against `final/pnl`, "Circuits match
uniquely" (33 742 devices, 33 708 nets; job 10800); OpenSTA on `final/nl` + `final/spef`, setup/hold worst slack
+0.886/+1.619 (max_ss), +24.234/+0.683 (nom_tt), +26.590/+0.278 (min_ff). The nom and min setup
figures are lower than the flow's +26.64 and +27.99, not yet explained; all are met and max_ss agrees.

## Gate-level simulation

Zero delay, random flop init, on the netlist of job 10776: boot 4/4, JTAG 3/3 and 21 of the 23 `sw/tests`
images pass (jobs 10784-10788, 10790-10798). `final/nl` differs from that netlist by one antenna diode
(`ANTENNA_ECO3_R1_1`) and one filler cell, so these were not rerun.

Not covered at gate level: `bus_fault` and `gpio_sync`. Their tests look up RTL signals that the netlist
does not have (10765, 10767).

## Base layout `ace_l7_p10`

The QSPI corner (top left) is the problem area. With qspi4's repair margins (30 % after global placement,
25 % after global routing) the design-repair cells overfilled it: GRT overflow 2645, 403 cells
unplaceable (DPL-0036). Margins of **10 %** on both (`config_ace_hz.yaml`) gave overflow 0 and a
clean base: route DRC 0, Magic/KLayout DRC 0, LVS 0, antenna 0, hold clean, max_ss setup -6.96 ns
(TNS -281, 78 endpoints).

Not enough on their own: GRT margin 0-20 %, GRT adjustment 0.1/0.2, density 82/90, a density cap on the corner.
20 % on both routed with 55 DRC and 64 LVS errors.

## ECO chain (`scripts/chain.sh`)

| step | job | max_ss setup (RCX, ns) | route DRC |
|---|---|---|---|
| base | 10710 | -6.96 | 0 |
| rip + timing ECO, margin 4.0, negotiation legaliser, antenna ECO | 10732 | -0.55 | 0 |
| in-place upsizing of 7 cells on the worst paths | 10750 | -0.05 | 0 |
| the same, neighbours may slide 10 um, PDN stripes blocked: 6 cells | 10753 | +0.58 | 0 |
| sign-off, bridges, full deck (first export, `d3d5242`) | 10754 | +0.57 | 0 |
| further in-place upsizing, sign-off | 10776 | +0.89 | 0, but 1 antenna violation |
| antenna ECO (one diode), sign-off, bridges, full deck: **in `final/`** | 10799 | +0.89 | 0 |

Extracted values are the only ones to trust. Estimates before rerouting were off by up to 12 ns.

What failed, and why:

- kingmohd's `-use_diamond_legalizer` on this OpenROAD moved cells up to 469 um; the reroute stuck at 45 k
  violations (10725, 10726).
- Setup-only timing ECO with the incremental legaliser: estimate +4.0, extracted -7.8 ns (10737).
- A second `repair_timing` on a repaired layout stops on RSZ-0074 (10739, 10740). With the placement
  estimate it ran: estimate +6.0, extracted -3.4 ns (10742).
- Slew ECO: no room for the larger QSPI cells (10732, 10741, 10742).
- Upsizing with free legalisation: 28 cells, some moved up to 251 um, predicted +2.0, extracted -0.9 ns (10747).
  `_0703_` alone went from 0.017 to 0.037 pF.

The method that worked, in `scripts/upsize.tcl`: try each larger cell on the extracted parasitics, keep the ones that help
the worst slack, and only where they fit beside their neighbours (`ECO_IN_PLACE=1 ECO_SHOVE_UM=10`). The legaliser
refuses cells under the vertical PDN stripes, so those columns are blocked. Then it moves nothing, the reroute
starts from under 100 violations, and the prediction holds to 0.1 ns. One round takes about 2 minutes.

`scripts/` also holds `base_prep.sh` (base hand-over), `resume.sh`, `check.sh` (LVS and STA on the exported files),
`lec.sh` and `gls.sh`.
