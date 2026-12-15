# Tapeout readiness review: Grouper (A12, ACE slot, Hazard3)

Date: 2026-12-15. Layout reviewed: `ace_hz_eco_final` (local run, see `reports/ace_hz_eco_15_12_2026/`).
RTL: `hz/ace-8k` at `91e11ab`. The only change since the layout's base `527ebd9` is an SDC comment.
Submission rules: the organisers' `integration_spec.md` (d-m-bailey/chipathon2026-integration,
branch `agent/project-padframe-makefile`, 2026-12-14) and the header of our `info.yaml`.

## Verdict

**Not ready to submit.** The layout is sound; every check below is clean. Three things block submission:

1. what `main` contains;
2. a sign-off waiver decision;
3. one `info.yaml` flag.

The pin DEF is resolved: the organisers' generator gives the placeholder exactly.

Two open RTL bugs need an explicit decision before tapeout.

## Blockers

| # | Blocker | Why it blocks | What closes it |
|---|---|---|---|
| B1 | ~~**`main` holds the old design.**~~ **Resolved 2026-12-15:** `work/tapeout-int` merged into `dev` and `main` (`0653bb4`), with `final/` = `ace_hz_int_signoff`. `origin/main` (`eb099f7`) has the 22-pin picorv32 `info.yaml` ("4KiB SRAM") and `final/` from job 9735 (ace-lite, picorv32). | `info.yaml` says "data will be pulled from main branch". The organisers read `info.yaml`, then `librelane/classic/lvs_config.json`, then `final/gds/grouper_soc_chip_core.gds` and `final/pnl/…pnl.v`. As things stand they would integrate picorv32 ace-lite. | Merge `hz/ace-8k` into `main`. Export the signed-off Hazard3 layout into `final/`: GDS, pnl, nl, def, lef, lib, sdf, spef. See B1a. |
| B1a | ~~**Which GDS goes in `final/gds/`.**~~ **Resolved 2026-12-15:** the bridged GDS (sha256 `00d9634e…`) is `final/gds/grouper_soc_chip_core.gds` on `main`. The flow's streamout does not connect the core ring to the padframe supplies, because `Odb.ApplyDEFTemplate` never copies power pins. Only `scripts/build_ace_pdn_bridges.py` adds the 6 VDD + 6 VSS bridges. | Without the bridges the core has no power. | Ship the **bridged** GDS as `final/gds/grouper_soc_chip_core.gds`. It is now verified: KLayout full-deck DRC 0, and **LVS from the bridged GDS, "Circuits match uniquely"**. That LVS was extracted from the GDS itself, not the DEF (`build/lvs_bridged/`, 2026-12-15). |
| B2 | ~~**Pin template is a placeholder.**~~ **Resolved 2026-12-15.** | — | The organisers' `Makefile.padframe project-def-A12/ACE` was run on our `info.yaml`, from `agent/project-padframe-makefile` as of 2026-12-14. It selects `ACE` for 30 pins and writes a DEF that is **identical to `A12_ACE_hz_placeholder.def`**: 240 / 240 pins with the same layer, shapes and positions, the same DIEAREA, and no blockages. Only the order of the JTAG entries in the file differs. No PnR re-run is needed. Re-diff if the organisers change their generator before integration. Issue #48 can be updated. |
| B3 | **Resolved 2026-12-15: waived** for `ace_hz_hzfix_signoff`, see `reports/ace_hz_hzfix_15_12_2026/WAIVER_49_slew_cap.md` (0 violators against library limits, job 10464). Original entry: ~~**Sign-off DRVs under the team's own policy** (#49, `a446202`). Clock-tree cap is waived to library limits; data nets stay at 0.2 pF. | At `max_ss` **77 data-net cap** violators remain (worst 0.258 pF, all `wire*` repair buffers), plus 15 at `nom_tt`. All **13 slew** violators are data nets in Hazard3; the worst is 3.92 ns against 3 ns, on `irq_ctrl.eirq_priority_u` and `u_cpu.core`. Clock cap: 76 / 70 / 62, waived. | Either fix them (repair the `wire*` buffers, add drive on the 13 slew nets), or write the waiver: every one is inside the library's own `max_capacitance` / 15.6 ns `max_transition`, and setup and hold are met with margin. |
| B4 | ~~**`info.yaml`: `drc_ready: false`.**~~ **Resolved 2026-12-15:** set to `true` with `ace_hz_hzfix_signoff` in `final/`. | It tells the organisers the data is not ready for integration DRC. | Set it to `true` once B1 and B2 are done. |

## Decisions needed before tapeout

| # | Item | Options |
|---|---|---|
| D1 | **#44 (H-1)**: a debug hart reset, `ndmreset`, or a bank switch with a pipelined peripheral access orphans a peripheral transfer that is still in progress. | Fix in RTL; this restarts PnR and sign-off. Or tape out with an erratum: firmware must not touch a peripheral right after the bank-switch store, and debuggers should halt before resetting. |
| D2 | **#45 (H-2)**: a store to a full SPI-master TX FIFO is held, then stalls IDLE transfers. This is an AHB violation. | Fix in RTL. Or erratum: firmware polls `TX_FULL` before every `DATA` store. |
| D3 | ~~**Boot ROM provenance** (#50).~~ **Resolved for `ace_hz_hzfix_signoff`:** `sw/boot/` holds its image (md5 `5c4d4f24…`). The GDS contains the boot ROM built locally by `pnr_slim.sh` (`boot.vmem` md5 `1263d5cc…`). The committed copy differs (`f34dd1d8…`, which predates 8 KiB). | Commit the exact `boot.vmem` / `boot.hex` that went into the layout, so the repo matches the mask ROM. |

## Gaps in verification (not blockers)

- **No firmware boot at gate level.** The final netlist has not loaded an image over UART, bank-switched and run from RAM. `test_chip_core_gl_fw.py` does this, but takes hours at 19200 baud.
  - This path exercises the bank-switch reset behind D1.
  - Run it at least once, e.g. with `FW_TEST=gpio_regs`.
- **No SDF-annotated gate-level simulation.**
- **RTL regression** (`grouper_soc_directed` FW_TESTs and block suites) has not been re-run against `91e11ab` in this review.
- **Formal coverage** of `cpu_ss` and `periph_ss` is bounded (BMC 20 / 40 clocks).

## Checked and clean

| Check | Result |
|---|---|
| Organisers' GDS eligibility (spec II.5) on the bridged GDS | one top cell `grouper_soc_chip_core`; exactly one `0/0` rectangle, `(0,0)-(1620,1620)` = the ACE `size_um` |
| `info.yaml` pins vs the ACE variant | 30 pins, capacity 32 |
| Power-group rule (spec 11) | one VSS and one VDD, so one valid group |
| Pin order and placeholder slots | the placeholder puts pins in canonical ACE order (W07-W22, N01-N16): `gpio_16..19` on N07-N10, JTAG on N11-N14 |
| Organisers' generated DEF vs placeholder | identical (240 / 240 pins, same DIEAREA); variant `ACE` selected |
| Placeholder terminal sets | inputs get `IN/PU/PD`; `jtag_tdo` gets the full bidir set, the same convention as the organisers' 22-pad DEF |
| Bridged GDS | DRC 0, LVS match |
| Setup / hold, 3 corners | +0.26 / +1.58 ns at `max_ss`; positive everywhere |
| Antenna, route DRC, Magic DRC, XOR | 0; re-measured from post-route |
| JTAG timing | `jtag_tck` is a 100 ns clock, asynchronous to `clk`, with I/O delays |
| STA unconstrained endpoints | 21, all first-stage synchronisers on async inputs (by design) |
| Gate-level sim, functional | 4 tests × flop-init 0 / 1 / random: all pass |
| riscv-formal on Hazard3, Grouper configuration | all pass |
| Export-control document | present (`docs/Export_Control_GF_Rev8.2_Grouper.docx`) |

## Suggested order

1. Decide D1/D2. If either is to be fixed in RTL, do it first: everything below depends on the RTL.
2. ~~Settle B2~~ (done: the organisers' DEF equals the placeholder).
3. If the RTL changed, re-run PnR, the ECOs and sign-off. Then close B3, by fix or by written waiver.
4. Run the gate-level firmware boot test on the final netlist.
5. ~~Export to `final/` with the bridged GDS~~ (done, `22a1d34`), and commit the matching boot ROM (D3).
6. ~~Merge to `main`~~ (done, `0653bb4`), then set `drc_ready: true` (B4).
