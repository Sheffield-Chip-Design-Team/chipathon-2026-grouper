# ace_hz_irqspis: seven interrupts and the SPI slave (18 Dec 2026)

RTL: `work/irq-spis` (`hw/rtl` as of `8743616`), on top of kingmohd's `ace_hz_qspi4_signoff`
(`fe67ecb`). New: every peripheral interrupt wired to Hazard3 (7 lines, fixed order, all off at reset),
GPIO edge interrupts on pads 16-19, and the register SPI slave (`docs/blocks/spi_s/`).
Run on the cluster: LibreLane 3.1.0.dev3, OpenROAD 26Q4-407 (qspi4 used 3.1.0rc1, locally).

## Sign-off `ace_hz_irqspis_signoff` (exported to `final/`)

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+0.57** | +26.64 | +27.99 |
| hold worst slack (ns) | +1.62 | +0.68 | **+0.28** |

| check | ace_hz_irqspis_signoff | ace_hz_qspi4_signoff |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| max_ss setup slack (ns) | **+0.57** | +7.38 |
| route DRC | 0 | 1 (pre-patch report) |
| Magic DRC, KLayout DRC, LVS, antenna, XOR, power grid | 0 | 0 |
| KLayout full deck, bridged GDS | M4.4, M5.4, MT.3: 1 each (density, #58) | same items |
| max slew / max cap violations | **1149 / 303** | 163 / 246 |
| disconnected pins | 2 (known) | 2 |
| utilisation (core / standard cells) | 0.873 / 0.749 | 0.861 |
| instances | 68 643 | 65 863 |

**Two things are weaker than qspi4:** the max_ss setup margin is thin, and the slew count is seven
times higher. Both need accepting (slew/cap under the #49 waiver) before this replaces qspi4.

Bridged GDS sha256 `b6f1bfbb065a67e5…`. Mask ROM unchanged (`check_mask_rom.sh`).

LEC: `final/nl` equals the base run's synthesis netlist, 3314 flops and macros paired; the one unpaired
flop (`fetch_addr[0]`) is proved constant 0.

Checks on the exported files (`scripts/check.sh`): netgen LVS of the bridged GDS against `final/pnl`, "Circuits match
uniquely" (33 741 devices, 33 708 nets); OpenSTA on `final/nl` + `final/spef`, setup/hold worst slack
+0.573/+1.618 (max_ss), +24.232/+0.681 (nom_tt), +26.589/+0.277 (min_ff). The nom and min setup
figures are lower than the flow's +26.64 and +27.99, not yet explained; all are met and max_ss agrees.

## Gate-level simulation

In progress at the time of this commit, on `final/nl`, zero delay, random flop init: boot, JTAG and all 23
`sw/tests` images. On the base netlist (before the ECO), boot 4/4, JTAG 3/3, `irq_sources` and `spi_s_loop` passed.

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
| sign-off, bridges, full deck | 10754 | +0.57 | 0 |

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
