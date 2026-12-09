# `results/slim_lite_10MHz_07_12_26/` — job 9637 (slim "lite" build, 10 MHz)

SGE job 9637, `librelane/classic/pnr_slim.sh` with `config_slim.yaml`
(`GROUPER_LITE`), 2026-12-07, exit 0. 1675 x 1110 um. This run is now the repo's
`final/`. It replaces `slim_lite_07_12_26` (16 MHz, which failed setup).

**Timing target: 10 MHz** (`CLOCK_PERIOD: 100`, was 62.5). It matches
`SYS_CLK_HZ`, so the boot ROM runs at 19200 baud as built.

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
| Setup, `max_ss` / `nom_tt` / `min_ff` | clean, +16.5 / +41.4 / +44.9 ns |
| Hold, `max_ss` / `nom_tt` / `min_ff` | clean, +1.81 / +0.76 / +0.26 ns |
| Max cap | 0 |
| **Max slew** | **1335 violations (`max_ss`, `nom_tt`) - still open** |
| Std cells / utilisation | 28,722 / 71% |

## Gate-level simulation

Routed netlist, zero delay, 10 MHz (`hw/pd/gl/gls_job.sh`; the `gls` job in
`.github/workflows/sim-ci.yml`).

| Suite | Flop power-up | Result |
|---|---|---|
| boot: pad controls, ROM greeting, 2-word RAM write/read-back | 0, 1, random | 3/3 each |
| `uart_echo`, `gpio_regs`, `gpio_echo`, `spi_m` | random | pass |

The firmware suites load the image straight into the SRAM models and boot it
with `B`, so the UART bulk load of an application is not covered. Zero-delay
simulation says nothing about timing; static timing above is the signoff.

## PSRAM on the SPI master

The APS6404L allows CE# low for at most 8 us (4 us extended grade). Command and
address are 32 SCK cycles, so at the 5 MHz SCK maximum one transaction fits
about 1 data byte, and none at the 2.5 MHz reset default. The simulation model
does not check this.

## `SYNTH_ABC_DFF` must stay false

With it true (all earlier configs) synthesis miscompiles picorv32: register-file
writes are lost and the netlist does not boot, with DRC, LVS and STA all clean.
Treat netlists from earlier runs as suspect until they have passed GLS. The full
(non-lite) configs now set it false too, but have not been re-run.

## Notes

- The boot ROM in this netlist was built during the run.
- At the time of this run `pnr_slim.sh` expected the source tree at
  `/foss/designs/grouper-sim/grouper`; it now finds the tree from its own location.
