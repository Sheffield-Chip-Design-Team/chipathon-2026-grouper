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
| 0, 1, 2 | SPI slave `SS`, `SCK`, `MOSI` | in |
| 3 | SPI slave `MISO` | out (`OE` from the SPI slave) |
| 4, 5, 6 | SPI master `SS`, `SCK`, `MOSI` | out |
| 7 | SPI master `MISO` | in |
| 8, 9, 10 | QSPI `SCK`, `CE_N[0]`, `CE_N[1]` | out |
| 11–14 | QSPI `SIO[0..3]` | in/out (`OE` from QSPI) |
| 15 | SPI slave `ATTN` | out |
| 16–19 | none (GPIO, with edge interrupts) | — |

How the mux works is in [GPIO](../gpio/index.md).

## Physical status

### Current layout: `ace_hz_rh4c`

`final/` on `main` and `dev` is run `ace_hz_rh4c` from 22 December 2026: the RTL these pages describe
(`reports/ace_hz_rh4c_21_12_2026/NOTES.md`):
- setup and hold are met in all three corners: max_ss setup +6.82 ns, hold +1.76 ns; min_ff hold +0.33 ns;
- route DRC, Magic DRC, KLayout DRC, XOR, LVS and antenna are clean in the LibreLane sign-off, and the netlist is
  equivalent to the RTL (LEC);
- the full KLayout deck finds only fill-density rules (DCF.1a ×4, M4.4, M5.4, MT.3), which the organisers' fill covers (#58);
- max slew / max cap at max_ss: 88 / 231 against the project limits of 3 ns and 0.2 pF, none over the library's own
  limits (#49);
- power enters only through the template's twelve supply fingers, with EM below its limits;
- the SRAM macros have the N-well fix for the fab's LU.4c rule (#59), confirmed by the fab's DRC on
  `ace_hz_em_signoff7` (v8-10); the fab's DRC has not run on `ace_hz_rh4c` itself;
- its boot ROM is the image in `sw/boot/` (`boot.vmem` md5 `5c4d4f24…`).

It replaced `ace_hz_em_signoff7` (`main` from 19 to 22 December; `reports/ace_hz_em_signoff7_19_12_2026/NOTES.md`), which
has the same RTL, pins and power network. [Known issues](../../system/known-issues.md) lists what is still open.

### Earlier layout: `ace_hz_hzfix_signoff`

`main`'s layout from 15 December 2026, before the SPI master fixes, the SPI slave and the peripheral interrupts
(`reports/ace_hz_hzfix_15_12_2026/NOTES.md`):
- setup and hold are met in all three corners: max_ss setup +0.155 ns, hold +1.30 ns; min_ff hold +0.189 ns;
- route DRC, Magic DRC, KLayout DRC, LVS and antenna are clean in the LibreLane sign-off;
- the full KLayout deck on the bridged GDS finds only M4.4, M5.4 and MT.3, and LVS extracted from the bridged GDS
  matches the netlist (31,324 devices);
- max slew / max cap at max_ss: 23 / 109 against LibreLane's defaults (#49);
- zero-delay gate-level boot tests pass with flops powered up random;
- its boot ROM is the image in `sw/boot/` (`boot.vmem` md5 `5c4d4f24…`, built with GCC 16.1.0).

### First candidate: `ace_hz_int_signoff`

Until 15 December 2026, `final/` on `main` held kingmohd's macro: run `ace_hz_int_signoff`, built from the RTL of `work/tapeout-int`, in the
1620 × 1620 µm ACE slot at 10 MHz. `final/gds/grouper_soc_chip_core.gds` is the flow streamout plus the west-edge PDN
bridges (`librelane/classic/scripts/build_ace_pdn_bridges.py`); without them the core ring has no supply. Checks on
the cluster tools (`reports/ace_hz_int_15_12_2026/PROVENANCE.md`):
- setup and hold are met in all three corners: max_ss setup +0.885 ns, hold +1.20 ns; min_ff hold +0.154 ns;
- Magic DRC, KLayout DRC, LVS and antenna are clean in a LibreLane re-sign-off;
- the full KLayout deck on the bridged GDS finds only the three die metal-coverage rules (M4.4, M5.4, MT.3), which
  the chip-level fill satisfies, and LVS extracted from the bridged GDS matches the netlist;
- zero-delay gate-level boot tests pass with flops powered up at 0 and at 1.

Still open:
- the slew and cap limits, counted against LibreLane's defaults rather than the library's (#49): 25 slew and 160 cap
  violations at max_ss;
- `drc_ready` in `info.yaml`.

The pin template matches the organisers' ACE DEF exactly. How that RTL differs from these pages:
[Known issues](../../system/known-issues.md#the-earlier-candidate-ace_hz_int_signoff).
