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
- Stages 1 to 5 and 7 have not been rerun from these copies. The edits to them are path
  substitutions only (`diff` against `build/pnr_rh4/` on the build machine shows them).
- The clock-tree patch (`librelane/classic/scripts/patch_cts_macro_buf.py`) was rewritten after
  the build; a rerun of stage 1 may size a few clock buffers differently from the built layout.
- Detailed routing is multi-threaded; a rerun is not expected to be bit-identical.

Result: GDS SHA-256 `069117687c490474b83a54a7b1a128f5fa02cc72cf2d54ca7a45a09acdd9ce2c`.
