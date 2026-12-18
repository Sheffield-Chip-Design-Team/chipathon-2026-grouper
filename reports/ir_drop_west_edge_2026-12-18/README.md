# IR drop of the submitted ACE build, redone with the SRAMs active and a west-edge supply

Date 2026-12-18. Design: `origin/main` @ `a2069aa`, `final/odb/grouper_soc_chip_core.odb`
(the Hazard3 ACE build, `ace_hz_hzfix_15_12_2026`, 1620 x 1620 um, 10 MHz).
Tools: OpenROAD 26Q2 (`hpretl/iic-osic-tools:chipathon26`), nom_tt 3.3 V, static analysis.
Nothing in the design, config or sign-off artifacts was changed; this is analysis only.

## Result

| Model | VDD worst | VSS worst | Sum |
|---|---|---|---|
| Submitted sign-off (`signoff_metrics.json`) | 0.056 mV | 0.070 mV | ~0.13 mV |
| Same ODB, macros forced active, PSM default sources (job 10614) | 0.62 mV | 0.29 mV | ~0.9 mV |
| Macros active, 4+4 sources on the west ring at the finger rows (A, 10633) | 14.7 mV | 28.6 mV | ~43 mV |
| Macros active, 1+1 source at the SW ring corner (B, 10633) | 21.4 mV | 34.7 mV | ~56 mV |
| **Macros active + 12 Metal2 fingers + via stacks, vsrc at finger tips (F, 10634)** | **16.5 mV (0.50%)** | **29.7 mV (0.90%)** | **~46 mV (~1.4%)** |
| Same, finger pins as sources, default source handling (P, 10634) | 22.0 mV (0.67%) | 33.1 mV (1.00%) | ~55 mV (~1.7%) |

Realistic range: **46-55 mV combined, ~1.4-1.7% of 3.3 V**. Against a 5% (165 mV) budget this passes
with about 3x margin. The sum of the two rail maxima is an upper bound (the worst points need not coincide).

## What was wrong with the sign-off IR number

1. **Current 50x too low.** Sign-off total power is 0.82 mW. The SRAM liberty power is state
   dependent (`when : "!CEN & GWEN"` etc.): write ~409 uW and read ~370 uW per macro at 1 MHz
   (datasheet `specs/4_Power_Consumption2.csv`, TT 3.3 V), i.e. ~3.2 mW per active macro at 10 MHz.
   Without activity on `CEN`/`GWEN`/`WEN` STA treats them as idle, so the 8 macros contributed ~0.
   Forced active (`CEN=0`, `WEN=0`, `GWEN=0` write / `1` read): total 42.6 mW write, 40.2 mW read,
   macros 25.8 mW. The logic+clock share (~17 mW: combinational 10.6, clock 3.9, sequential 2.4) is also far above
   sign-off, and is the more realistic figure for ~2.9k flops, ~750 clock buffers and ~16k
   combinational cells at 10 MHz. So sign-off understated the logic as well as the SRAMs. The cause
   is not established. It is NOT the SPEF: job 10636 reads `final/spef/nom` (399 unannotated drivers, the
   same 399 tie nets as in sign-off) and power is identical to the last digit before and after
   (17.8 mW with the macros left at default activity, of which macros 0.93 mW; 42.6 mW with them
   forced active). Job 10635 (fingers model + SPEF) gives the same IR numbers as 10634. Not tested:
   whether the sign-off power was taken at a stage with ideal clocks or different input activity.
2. **Sources were everywhere.** The ODB carries 66 VDD and 66 VSS boundary pins on Metal4/Metal5 on all
   four die edges. PSM treats those as supplies. The real chip is fed only through six VDD and six VSS
   Metal2 fingers on the **west** edge (x 0..1 um; VSS y 16.4-88.6, VDD y 116.4-188.6). The bridges
   from `build_ace_pdn_bridges.py` are added after streamout, so they were not in the analysed ODB.
   Moving the supply to the west edge is what raised the drop ~25-100x.

## Method

`scripts/west2.tcl` (job 10634):
- reads the origin/main final ODB, SDC and the std-cell and SRAM nom_tt liberty files;
- forces all 8 `u_sram_macro` instances active (write case);
- `scripts/model.tcl` destroys the 132 existing power boundary pins, then adds, in memory only, the
  12 fingers exactly as `build_ace_pdn_bridges.py` does: Metal2 from x 0 to the ring's outer edge
  (VSS 6.12, VDD 13.12), a Via2 and a Via3 cut array per finger (3008 cuts total, matching the
  ECO notes), landing on the west Metal4 ring (VSS x 1.12-6.12, VDD x 8.12-13.12), plus a 1 um Metal2
  boundary pin per finger. Finger spans come from `A12_ACE.def` (`scripts/fingers.tcl`, nm);
- runs `analyze_power_grid` for VDD and VSS two ways: pins as sources (P) and a `-vsrc` point at
  each finger tip, x 0.5 um (F). PSM reported all shapes connected on both nets.

The ring itself (job 10616, `scripts/ring.tcl`): VSS outer / VDD inner, 5 um wide, full die length;
VSS Metal4 x 1.12-6.12 and 1613.4-1618.4, Metal5 y 1.68-6.68 and 1612.28-1617.28;
VDD Metal4 x 8.12-13.12 and 1606.4-1611.4, Metal5 y 8.68-13.68 and 1605.28-1610.28.

## Findings

- Fingers and via stacks add only ~2 mV (VDD) and ~1 mV (VSS) over the same sources placed directly
  on the ring (case A vs F). The drop is set by the ring and mesh spreading one west-edge entry
  across 1.6 mm, not by the bridges.
- VSS is the weaker rail: its fingers land on the outer ring at x 1-6 um.
- Where the worst point sits was not extracted (`ir_*_VDD.csv` voltage maps were written on the cluster but not copied here).

## Limits

- Static nom_tt only. No dynamic or peak-current analysis, no ss/ff corner, and IR drop is not fed
  back into timing. The read case matches the write case on VDD (0.62 mV in the default-source run)
  and was not repeated with fingers.
- Default switching activity for logic; only the macro activity was forced. 100% macro duty is
  pessimistic (the SRAM is not accessed every cycle).
- Fingers are modelled as geometry plus resistive vias from PSM's tech resistances; no pad,
  bond-wire or padframe resistance upstream of the fingers.
- The fingers were not in the LVS or the sign-off ODB; this is a model of the shipped GDS bridges.
- Job 10613 failed (`PSM-0079`, no supply voltage set) and is kept only as a log.

## Re-running

Stage `core.odb`, `core.sdc` and `sram_tt.lib` in `/srv/eda/shared/grouper_ir_active/` (from origin/main
`final/odb`, `final/sdc` and the SRAM submodule), then
`hqsub --image chipathon26 --cpus 4 --mem 6G --project chipathon-2026-grouper scripts/job_west2.sh`.
Ask for 6 GB or less: a 16 GB request could not be placed and sat queued.

## Why was the sign-off power so low? (investigated 2026-12-18, NOT resolved)

Sign-off `power__total` 0.82 mW (internal 0.538, switching 0.253, leakage 0.0284 mW).

Established:
- LibreLane's `sta/corner.tcl` takes power from `sta::design_power` with no activity override, the same
  as this analysis. The unsuffixed `power__*` metrics are the per-corner values of one corner.
- It is the **max_ss corner**: sign-off leakage 28.4 uW matches max_ss leakage in job 10640 (28.3 uW);
  nom_tt leakage is 5.4 uW and min_ff 6.0 uW.
- At that corner this analysis (default activity, same ODB, SDC, libs) gives 14.8 mW total
  (internal 9.75, switching 5.03), i.e. dynamic power ~19x above sign-off. All three corners are
  nowhere near 0.82 mW: nom_tt 17.8 mW, min_ff 21.6 mW, max_ss 14.8 mW (job 10640).

Ruled out (each re-run changed nothing): SPEF (10636), macro activity, corner definitions and
per-corner library reads (10640), time/cap/resistance units and clock period (10641/10642: both
clocks read as 100 ns = 10 MHz).

The sign-off run's own reports were obtained from James's run directory
(`ti-hzfix/eco/10441/signoff-10441/.../runs/ace_hz_hzfix_signoff/10-openroad-stapostpnr/*/power.rpt`,
copied to `logs/signoff_10441_power/`). max_ss total 8.185577e-04 W is exactly `power__total`. Per group,
max_ss, sign-off vs this analysis (job 10640, same ODB, default activity):

| Group | Leakage sign-off / here | Dynamic sign-off / here (mW) |
|---|---|---|
| Sequential | 2.068e-6 / 2.05e-6 W | 0.138 / 1.99 |
| Combinational | 1.101e-5 / 1.10e-5 W | 0.165 / 8.83 |
| Clock | 1.307e-5 / 1.31e-5 W | 0.487 / 3.18 |
| Macro | 2.24e-6 / 2.17e-6 W | 0 / 0.79 |

Leakage agrees group by group, so the netlist, libraries and corner are the same. Only dynamic power
differs, by 7x (clock) to 55x (combinational), and the macros show exactly 0 dynamic power in sign-off.
So the sign-off STA saw far less switching activity than this analysis does; it is not a different
design, library or corner. The macro 0 means the flow saw no activity reaching the macro clock pins.

### Replicating the flow's own STA step (jobs 10706, 10708, 10709, 10719)

The sign-off STA step is standalone OpenSTA (`sta -no_splash -exit sta/corner.tcl`) on
`07-openroad-fillinsertion/*.nl.v`, the config SDC `grouper_chip_core.sdc`, and
`09-openroad-rcx/max/*.max.spef` (James's run folder, copied to `/srv/eda/shared/grouper/signoff_10441_run`).
Replaying exactly those inputs at max_ss gives **21.1 mW**, not 0.82 mW, and it stays 21.1 mW when
the SDC is swapped for `final/sdc` (identical), when the flow's timing reports are run first (hold/setup
paths, unconstrained, slew/cap checks, parasitic annotation, check_setup), with a named corner and
`-corner` reads, and on the default `2026.10` image (21.3 mW; the sign-off log carries that image's
`ORD-0032 ... None` thread warning). So netlist, SDC, SPEF, libraries, report order, corner handling
and tool image are all excluded as the cause. The flow's 0.82 mW is not reproducible from its own inputs.

Not tried: the flow's pad-library read (the `gf180mcu_fd_io` ss lib did not load on `chipathon26`),
LibreLane's per-process environment (`_CURRENT_*`, `lln::set_sta_cmd_corner`), or anything in the
flow's process environment that OpenSTA reads. Decisive test for someone with access: re-run
`sta -no_splash -exit .../sta/corner.tcl` for max_ss from the original run directory and compare.

Practical conclusion: do not quote 0.82 mW. A default-activity OpenSTA run of the same inputs gives
~15-22 mW; with the SRAMs accessed every cycle ~43 mW (job 10614). The IR analysis above uses the latter.
