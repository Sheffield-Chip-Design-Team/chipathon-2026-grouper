# ace_hz_qspi2: PnR and sign-off of work/qspi-tapeout

Local run (LibreLane from `~/Documents/EDAs`), the same chain that produced
`ace_hz_qspi_signoff2` on 16 Dec 2026, re-pointed at this kit. The helper
scripts are copies of the ones in the old scratchpad
(`/private/tmp/claude-502/s/297529991864/scratchpad/eco`), with paths changed.

Inputs: the committed HEAD of `work/qspi-tapeout` (`00_base.sh` refuses to start
with uncommitted changes under `hw/`, `sw/boot/` or `librelane/`),
`config_ace_hz.yaml`, the committed boot ROM image, PDK in
`/Users/el1mre/Documents/Grouper/gf180mcu`.

LibreLane: `librelane-3.1-venv`, now 3.1.0rc1. `ace_hz_qspi` was built with
3.1.0.dev8, so differences against it can be partly the tool.

## Stages

| # | Command | Output | Time (16 Dec run) |
|---|---|---|---|
| 0 | `bash 00_base.sh` | `librelane/classic/runs/ace_hz_qspi2{_syn,}` | ~20 min |
| 1 | `bash 01_base_prep.sh` | `base/`, prints the routed max_ss setup WS | minutes |
| 2 | `BASE_SS_WS=<ws> bash chain_local.sh > out/chain.log` | rip, timing ECO, antenna ECO 2, slew ECO, antenna ECO 3, LibreLane sign-off `ace_hz_qspi2_signoff`, PDN bridges, KLayout full deck | ~1.2 h |
| 3 | only if slew/cap remain high: `drvfix.tcl` + `apply2.tcl` to make a DRV-fixed odb, then `DRV_DIR=<dir> ANT=ant4 ANT_NAME=ANTENNA_ECO4 SIGN_TAG=ace_hz_qspi2_signoff2 bash chain4.sh` | second sign-off | ~1 h |

On this Mac's OpenROAD the timing ECO's legalisation fails (`DPL-0036`) with
the chain's default `-incremental -use_diamond_legalizer`, as it did on 16 Dec.
Run stage 2 with the full diamond legaliser and no slew/cap margin (the 16 Dec
`v3_nomargin_full` settings):
`BASE_SS_WS=<ws> ECO_DPL_FLAGS="-use_diamond_legalizer" ECO_SLEW_MARGIN=0 ECO_CAP_MARGIN=0 bash chain_local.sh`
(`SKIP_RIP=1` reuses `out/rip` from an earlier attempt).

For the DRV pass (`drvfix.tcl` then `apply2.tcl`) and `clkclone.tcl` the
opposite holds: use `ECO_DPL_FLAGS="-incremental -use_diamond_legalizer"`.
With 153 buffers the full legaliser moved 3017 existing cells and detailed
route stalled at ~19k shorts; incremental moved 44 and routed to 0. Set
`ECO_BUF_PREFIX=drv2_buf_` (the slew ECO already made `slew_buf_*`).

Times are from file timestamps of the 16 Dec run. Stage 3 was hand-driven last time (`chain3.sh`, then `chain4.sh`); check the
numbers after stage 2 before running it.

## Targets (from ace_hz_qspi_signoff2)

- setup/hold violations 0 in all three corners (last: max_ss setup +6.41 ns,
  min_ff hold +0.25 ns)
- route DRC, Magic DRC, KLayout DRC, LVS, antenna: 0
- max slew / max cap no worse than 73 / 214 (the 33 / 202 figure was the
  later local ECO) ; disconnected pins 2 (known)
- KLayout full deck on the bridged GDS: clean apart from the known metal-fill
  density items (#58)
- SIO read setup slack in the SDC report (was +41 ns at ss)

## Disk

About 14 GB: base run ~3 GB, `out/` ~2 GB, each sign-off copies the worktree
(~2.2 GB) plus its run (~4.5 GB in all). 22 GB was free on 17 Dec 2026.

## After sign-off

LEC of the netlist against the RTL, firmware GLS (add `qspi_mem`, `qspi_xip`,
`psram_boot`), physical checks as for `hzfix`.
