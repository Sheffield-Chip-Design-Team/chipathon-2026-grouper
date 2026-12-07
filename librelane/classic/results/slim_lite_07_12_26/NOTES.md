# `results/slim_lite_07_12_26/` — job 9595 (slim "lite" build)

SGE job 9595, `librelane/classic/pnr_slim.sh` with `config_slim.yaml`
(`GROUPER_LITE`), 2026-12-07, exit 0. 1675 x 1110 um, 16 MHz. This run is now the
repo's `final/`.

## Reduced feature set (for the time being)

| | |
|---|---|
| Kept | CPU, 4 KiB SRAM, boot ROM, UART, GPIO, SPI master (pads 4-7) |
| Removed | QSPI, SPI slave, external peripheral window, debug unit (`dbg_ctrl`) and its SPI-slave debug port |
| Fixed | pad CS/SL/PU/PD tied to 0 (CMOS input, fast slew, no pulls); ports kept |
| Reset defaults | pads 4-7 on SPI master, only pad 7 (MISO) input-enabled |

**Debug is limited to the UART boot ROM**: memory read (`R`), write (`W`) and
boot-from-RAM (`B`). There is no CPU halt, step, register access or trace.

The removals are all under `` `ifdef GROUPER_LITE ``; without the define the RTL
still builds the full SoC (lint passes both ways).

## Signoff

| Check | Result |
|---|---|
| Route DRC, Magic DRC, KLayout DRC, LVS, antenna, XOR, power grid | 0 |
| Hold | clean, worst +0.26 ns (`min_ff`) |
| Setup, `nom_tt` / `min_ff` | clean, +22.7 / +26.2 ns |
| **Setup, `max_ss_125C_3v00`** | **FAILS: 64 violations, worst -6.67 ns, TNS -171 ns** (8 SRAM input pins among them) |
| **Max slew** | **1400 violations** (`max_ss` and `nom_tt`) |
| Std cells / utilisation | 28,734 / 71% |

This is **not** a clean timing signoff at the slow corner.

## Gate-level simulation

Routed netlist, zero delay, flops powered up as 0, 1 and random: 3/3 tests pass
each (`hw/pd/gl/gls_job.sh`). The tests cover pad controls at reset, the boot
greeting and a 2-word RAM write/read-back over UART. **Not** covered: SPI master,
GPIO registers, boot-from-RAM.

## `SYNTH_ABC_DFF` must stay false

With it true (all earlier configs) synthesis miscompiles picorv32: register-file
writes are lost and the netlist does not boot, with DRC, LVS and STA all clean.
Treat netlists from earlier runs as suspect until they have passed GLS. The full
(non-lite) configs now set it false too, but have not been re-run.

## Notes

- The boot ROM in this netlist was built during the run (71 words); the
  committed `sw/boot/boot.vmem` came from a different toolchain.
- `pnr_slim.sh` expects the source tree at `/foss/designs/grouper-sim/grouper`.
