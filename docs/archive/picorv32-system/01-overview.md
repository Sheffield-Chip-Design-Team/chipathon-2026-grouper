::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 1. Overview

GrouperSoC is a single-master microcontroller:

- `RV32E` (16 registers) with `M` and `C`, from `picorv32`
- 4 KiB SRAM from four GF180MCU 1024 x 8 macros
- A boot ROM holding a UART loader
- AHB-Lite peripheral bus: UART, GPIO, SPI master, SPI slave, QSPI
- 16 GPIO pads with per-pad alternate functions
- UART receive and error interrupts, bus-error interrupt, CPU timer

## Configurations

|  | Full | Lite (`GROUPER_LITE`) |
| --- | --- | --- |
| CPU, SRAM, boot ROM | yes | yes |
| UART, GPIO, SPI master | yes | yes |
| SPI slave, QSPI | yes | no |
| External peripheral window | yes (tied off at the top) | no |
| Debug unit | yes | no |
| Pad CS, SL, PU, PD | software controlled | tied to 0 |
| Hardened | no current build | **yes, the current `final/`** |

A third define, `DEBUG_PERIPH`, adds a simulation-only print and trace peripheral.

## Block diagram

```
grouper_soc_top
 ├─ reset_controller, reset buffer, GPIO synchronisers
 └─ digital_ss
     ├─ cpu_ss      picorv32, memory decode, bank switch, dbg_ctrl
     ├─ rom_ss      boot ROM          (native memory port)
     ├─ ram_ss      4 x SRAM macro    (native memory port)
     └─ periph_ss   interconnect_ss   (AHB-Lite)
                     ├─ ahb_uart
                     ├─ io_ss ── ahb_gpio_ctrl + pad mux
                     ├─ ahb_spi_m
                     ├─ ahb_spi_s   *
                     ├─ ahb_qspi    *
                     └─ external window *        * not in Lite
```
