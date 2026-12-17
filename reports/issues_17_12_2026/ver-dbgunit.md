# Clean-up: archive the picorv32 debug-unit acceptance test (debug_unit target, test_debug.py, test_debug_heartbeat.c)

Labels: enhancement

## Body

**Area:** `hw/tb/top/`, `sw/tests/`. **Found:** verification review, 17 Dec 2026.

### What happened
The `debug_unit` target of `grouper_soc_directed`, its cocotb suite `test_debug.py`, its `build_fw_heartbeat` hook and the firmware `sw/tests/test_debug_heartbeat.c` exercise the picorv32-era Debug Unit over the SPI slave. Neither block is in the Hazard3 SoC (whose debug path is the JTAG DTM), so the target could not pass, and `debug_heartbeat` still appeared in `build_fw.sh --list` and in CLAUDE.md's regression list.

## Closing comment

Done in <COMMIT-B>: the three files and the target moved to `docs/archive/debug_unit/src/` (with a README on how to revive them), references in `.github/sim-ci-targets.yaml` and CLAUDE.md updated. The commented-out `debug_bring_up` CI leg is labelled as archived.
