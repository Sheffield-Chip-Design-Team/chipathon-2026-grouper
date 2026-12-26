# Scripts that built `ace_hz_rh4c`

The re-harden of the Hazard3 ACE build with the RTL unchanged. These are the scripts as run on
21 Dec 2026, copied out of the gitignored `build/pnr_rh4/` with machine paths replaced. `all.sh`
runs every stage in order. They write to `build/pnr_rh4/` (set `RH_WORK` for another folder).

Tools: LibreLane 3.1.0rc2, OpenROAD fork lln-26.4.post5, open_pdks gf180mcuD 354ca965, found
under `EDAS` (default `~/Documents/EDAs`). Config: `librelane/classic/config_ace_hz_rh4.yaml`.

| Stage | Script | Input | Output (under `$O`) |
|---|---|---|---|
| 1 | `flow.sh` | config | LibreLane run `ace_hz_rh4` |
| 2 | `01_base_prep.sh`, `chain_local.sh` (`STOP_AFTER_ANT=1`) | routed run | `rip`, `teco`, `ant` |
| 3 | `next.sh` three times (`drvfix.tcl`, `risk.sh`, `run.sh` -> `apply6.tcl`) | `ant` | `d1`, `d2`, `d3` |
| 4 | `ant_d3.sh` | `d3` | `ant3` |
| 5 | `rh4b.sh` (`SRAM_IN=$O/ant3/final`) | `ant3` | `sramb1`, sign-off `ace_hz_rh4b` |
| 6 | `h1.sh` (`h1_changes.tcl`) | `sramb1` | `h1` |
| 7 | `rh4c.sh` | `h1` | sign-off `ace_hz_rh4c`, `drc_rh4c` |

`../changes/d1..d3_changes.tcl` are the change lists stage 3 generated and applied in the
original build, kept as a record: `drvfix.tcl` regenerates them from the layout.

What is and is not checked:

- Stage 6 was rerun from these copies and compared with the original; see the commit message
  that added this folder for the result.
- Stage 1 was rerun in full as `ace_hz_rh5` with the rewritten clock-tree patch
  (`librelane/classic/scripts/patch_cts_macro_buf.py`): final netlist and DEF are byte-identical
  to `ace_hz_rh4`, so the flow is deterministic on this machine.
- Stages 2 to 5 and 7 have not been rerun from these copies. The edits to them are path
  substitutions only (`diff` against `build/pnr_rh4/` on the build machine shows them).

## Checks on the result (`checks/`)

The runners behind the rh4c check results. Each sources `checks/common.sh`, reads the sign-off
run's `final/` (`FINAL` overrides) and writes to `build/rh4c_checks/` (`CHECK_OUT` overrides).

| Script | What it runs | Needs |
|---|---|---|
| `lec_sta_cdc.sh` | `hw/pd/lec/run_lec.sh`, `run_sta_derate.sh`, `run_rst_clk_cdc.sh` | synth-only run `ace_hz_rh4_syn` |
| `gls.sh` | Icarus gate-level: boot (flops 0, 1, random), JTAG, 21 firmware images, two SDF boots | RISC-V GCC (`CROSS`), the repo venv |
| `cvc.sh` | `hw/pd/gl/cvc/run_cvc.sh`: zero delay, both timed corners, two negative controls | docker image `pqc-cvc:7.00c` |
| `ir_em.sh` | static IR per corner, EM for 14 SRAM cases (`hw/pd/checks/em_*`) | the sign-off run folder itself |
| `dynir/run.sh` | supply droop (`dyn_ir.py`) and the hold bound under it (`dyn_ir_fit.py`, `dyn_ir_hold.py`) | the EM solves of `ir_em.sh` |
| `organisers_audit.sh` | the organisers' `validate-info` and `chipathon-audit --strict` on a git ref, a renamed-port control, and their generated pin template against ours | checkouts of their two repos (versions in the script), cmake, a Python with PyYAML and requests |

`sdf_allowlist_rh4c.txt` is the list of SDF annotation diagnostics accepted for this netlist: the
two IOPATH messages, at each corner, of its one `xnor2_1` (`u_qspi._2156_`). The list in
`hw/pd/gl/cvc/` still belongs to the layout in `final/` (`ace_hz_em_signoff7`).

Result: GDS SHA-256 `069117687c490474b83a54a7b1a128f5fa02cc72cf2d54ca7a45a09acdd9ce2c`.
