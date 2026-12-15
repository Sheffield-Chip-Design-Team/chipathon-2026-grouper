---
title: "chip_core: pads and the hardened macro"
---

`hw/pd/grouper_soc_chip_core.sv` is the macro LibreLane hardens for the ACE slot (`librelane/classic/config_ace_hz.yaml`,
1620 × 1620 µm). It wraps `grouper_soc_top` in a flat, pad-facing port list: one net per pad control line, with the
fixed controls tied to constants. [Specification](spec.md) · [Verification plan](verification.md)

## Pad list

The slot has 30 pads. The pad cells are in the padring that the organisers' integration provides. `chip_core` drives
each cell's control pins.

| Pad | Type | Direction | Function | Fixed controls |
| --- | --- | --- | --- | --- |
| `VSS`, `VDD` | ground, power | — | supplies | — |
| `clk` | Schmitt input | in | 10 MHz system clock | no pull |
| `rst_n` | Schmitt input | in | chip reset, active low | no pull |
| `uart_rx` | CMOS input | in | UART receive (boot load) | no pull |
| `jtag_tck` | CMOS input | in | JTAG clock | pull-down |
| `jtag_tms`, `jtag_tdi` | CMOS input | in | JTAG | pull-up |
| `jtag_tdo` | bidirectional | out | JTAG data out | `OE` 1, `IE` 0, no pull |
| `uart_tx` | bidirectional | out | UART transmit | `OE` 1, `IE` 0, no pull; idles high |
| `gpio_0`–`gpio_19` | bidirectional | in/out | GPIO and alternate functions | every control from the GPIO block; `PDRV` 0 |

With the pulls, an unconnected JTAG port holds the TAP in reset/idle. Drive strength (`PDRV0/1`) is fixed at its lowest
setting on every bidirectional pad.

## GPIO alternate functions

| Pads | `GPIO_ALTSEL` = 1 | Direction |
| --- | --- | --- |
| 0–3 | none (GPIO only) | — |
| 4, 5, 6 | SPI master `SS`, `SCK`, `MOSI` | out |
| 7 | SPI master `MISO` | in |
| 8, 9, 10 | QSPI `SCK`, `CE_N[0]`, `CE_N[1]` | out |
| 11–14 | QSPI `SIO[0..3]` | in/out (`OE` from QSPI) |
| 15–19 | none (GPIO only) | — |

How the mux works is in [GPIO](../gpio/index.md).

## Physical status

The 2026-12-15 report signs off the macro, run `ace_hz_eco_final` on `033a309`:
- setup and hold are met in all three corners (max_ss setup WNS +0.26 ns);
- route DRC, Magic DRC, KLayout DRC, LVS, antenna and XOR are clean.

Still open:
- the slew and cap limits, counted against LibreLane's defaults rather than the library's (#49);
- the pin template, which is a placeholder until the organisers' 30-pad DEF arrives (#48);
- the RTL fixes in `052a550` and `62d516d`, which are not yet in a signed-off netlist.
