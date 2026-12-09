# DIARY

Running log of what was done, found and left open, newest entry first. Claude appends an
entry at the end of each working session or after any significant finding, so state survives
a disconnect. Keep entries factual: what ran, what the result was, what is next.

## 2026-11-03 - PnR baseline status check (branch `area-reduction-plan`)

**Context.** The user is working on getting the edits through PnR, using their own sequence
rather than the CLAUDE.md plan. This entry only checks the recent runs.

**Local machine.** There is no verilator, iverilog, yosys or riscv gcc here, so lint and
simulation cannot run locally. `hqsub` is available, so every sim and PnR goes through SGE.
`fusesoc ... --target=lint` fails locally with `verilator: No such file or directory`.

**Recent SGE jobs (7189-7197, all FAILED, none reached signoff).**

| Job | Tag | Ran | Failure |
|---|---|---|---|
| 7189 | areafull | 6m | CTS, `DPL-0036` detailed placement failed |
| 7190 | basefull | 9m | CTS, `DPL-0036`; DPL-0034 lists 1473 failed instances at 0.721 utilization |
| 7192 | prereset | 37s | exit 1, not investigated |
| 7193 | prereset | 25s | exit 2, not investigated |
| 7194 | prereset | 10m | `DPL-0036` in DiodeInsertion (after "Unable to repair all setup violations") |
| 7195 | westhalo (`config_westhalo.yaml`) | 6m | CTS, `DPL-0036` |
| 7196 | prereset_ctl | 41s | Lint: Verilator `MULTIDRIVEN` on `data_r` in `hw/rtl/common/sync.sv:28`, via `u_uart_rx.u_sync`. |
| 7197 | prereset_ctl | 9m | `DPL-0036` in DiodeInsertion (`antenna_repair.tcl`), only 2 instances failed |

**Reading.**
- The baseline does not pass PnR in any variant. The blocker is detailed-placement legalisation
  (`DPL-0036`), not timing.
- `basefull` (7190) and `areafull` (7189) fail at CTS with about 1.5k instances unplaced, at
  roughly 72% utilization. `prereset_ctl` (7197) gets furthest: it fails only at diode
  insertion with 2 unplaceable instances. That is the closest to passing.
- The westhalo obstruction config (7195) still fails at CTS, so it did not fix the problem.
- 7196's lint failure is probably already fixed: HEAD `fc42cc0` restored the FPGA guard on the
  `sync.sv` initial block, and 7196 may have run before that. Not confirmed.
- CLAUDE.md warns about DPL-0036 in the SE corner (earlier jobs 5329/5331). I did not check
  which instances failed or where they sit. The place to look is the DPL-0035 lines in the job
  logs, or `runs/<tag>/*/` for the failing stage.

**Follow-up: where 7197 fails (checked later same day).**
- The failing step is `40-openroad-repairantennas/1-openroad-diodeinsertion` (antenna repair after
  global routing: 71 -> 43 antenna violations, 33 jumpers inserted), not diode insertion on ports.
- The 2 unplaceable instances are `u_spi_s.u_core._1342_` and `._1833_`, both `clkinv_1`, placed at
  about (7.8, 117.6) um and (12.9, 58.8) um in the pre-repair DEF
  (`39-odb-diodesonports/2-openroad-detailedplacement/grouper_soc_chip_core.def`).
  That is the WEST edge, not the SE corner. Die is 1675 x 1110 um.
- Not yet checked: what blocks legalisation there (PDN stripes, pin/halo keep-outs, density),
  and why westhalo (7195) still failed at CTS.

**Diagnosis of 7197 (jobs 7198, 7199; probe scripts in `/srv/eda/designs/james/grouper-sim/diag7197/`).**
- 7198 loaded the pre-repair odb. Both failing cells are in the west pocket: rows run from the left endcap
  (x 6.72-7.84) to a ~5.6 um gap at x 20.16-25.76 in every row, which lines up with the Metal4 VDD strap
  (20.44-25.48). No blockages in the odb. `check_placement` is clean and a plain `detailed_placement`
  on the pre-repair odb legalises with 0 moves, so the pre-repair placement is legal.
- 7199: the pocket (x 7.84-20.16, 12.3 um wide) has 0 free sites in 84 of 275 rows and <3 um free in
  most others. That leaves almost no room for antenna diodes/jumpers there.
- 7199 also re-ran `repair_antennas gf180mcu_fd_sc_mcu7t5v0__antenna -iterations 3 -ratio_margin 10
  -allow_congestion` standalone on the same odb and it SUCCEEDED (rc=0, 80 diodes), though the
  negotiation legaliser warned DPL-0701 (did not converge, 1 violation left) in iteration 2 and had
  to use diamond recovery. The flow's run differs by loading liberty + SDC (GRT-0300 "timing not
  available" here), which changes net ordering, so the outcome is marginal and path-dependent.
- Conclusion: not a hard blockage. The west pocket is saturated, so antenna repair succeeds or fails
  on legaliser luck. The root cause is not proven.
- Candidate fixes, none tried: keep-out or lower density on the west pocket only; reduce antenna
  violations upstream so fewer diodes are needed; replay the flow step with the real SDC/libs
  (`librelane ... --from OpenROAD.RepairAntennas` from the 7197 run state) to confirm it
  reproduces deterministically.

**Replay of the antenna-repair step (jobs 7201-7209, scripts `diag7197/replay*.sh`).**
- Method: copy the `grouper-pre` tree to `/foss/runs/pnr-7197/grouper` (the state files hold absolute
  paths), stage run dir `39-odb-diodesonports` plus every file its `state_out.json` references, then
  `librelane config.yaml --with-initial-state .../39-odb-diodesonports/state_out.json
  --from OpenROAD.RepairAntennas --to OpenROAD.RepairAntennas`. About 30 s per try, so antenna/legaliser
  experiments no longer need a 10-minute full run. (A "DONE exit 0" from hqstat only means the script
  finished; check the `===== exit N =====` line.)
- 7201 reproduces the failure with the real SDC/libs: same `DPL-0036`, first victim is again
  `spi_s.u_core._1342_`, second is a uart_tx shift cell this time. So the failure is robust and the
  victim cell varies. The standalone run in 7199 (no timing) was the odd one out.
- Variants (all via config overrides, none helped):
  | Job | Setting | Antenna viol. found -> after jumpers | Result |
  |---|---|---|---|
  | 7202 | MARGIN 0 | 58 -> 32 | DPL-0036, 2 cells |
  | 7205 | MARGIN 5 | 61 -> 35 | DPL-0036, 4 cells |
  | 7209 | MARGIN 20 | 82 -> 51 | DPL-0036, 2 cells |
  | 7206 | MARGIN 0, ITERS 5 | 58 -> 32 | DPL-0036, 2 cells |
  | 7207 | ITERS 1 | 71 -> 43 | DPL-0036, 2 cells |
  | 7208 | ITERS 6 | 71 -> 43 | DPL-0036, 2 cells |
  | 7204 | JUMPER_ONLY | 71 -> 43, stays 43 | flow completes, but 43 antenna violations remain unrepaired, so not a fix |
- Conclusion: the very first diode legalisation pass fails whatever the diode count (32-51 violations to
  fix). Tuning antenna-repair parameters will not fix it. The fix has to give the west strip more
  room at placement time (or move the cells out of it), then be validated with the full flow.

**Not done / next.**
- Try placement-side fixes for the west strip (keep-out / local density / padding), then check with the replay loop and finish with a full run.
- Confirm whether 7196's lint error persists on current HEAD. Needs a verilator host, so
  submit a lint job rather than running locally.
- 7192 and 7193 died in seconds and were never read.
- RTL verification of the area edits (`docs/hardware/verification/Area Reduction - RTL
  Verification Items.md`) is still entirely unsimulated.

**Working-tree state.** Uncommitted: `cpu_ss.sv` (`ENABLE_REGS_DUALPORT` 0),
`small_sync_fifo.sv`, `spi_m_tx.sv`, `spi_s_core.sv` (reset-less storage), the two skill edits,
`config_westhalo.yaml`, the verification-items doc, and `reports/placement_7194.png`.
