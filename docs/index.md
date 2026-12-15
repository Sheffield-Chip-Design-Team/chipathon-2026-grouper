---
title: "GrouperSoC"
---

A small RISC-V microcontroller on GF180MCU, built by the Sheffield Chip Design Team for the 2026 Chipathon. It has:
- a Hazard3 RV32EMC core with JTAG debug;
- a 1 KiB boot ROM that loads programs over the UART;
- 8 KiB of SRAM;
- a UART, 20 GPIO pads, an SPI master and a QSPI controller on AHB-Lite.

These pages describe branch `dev` (RTL identical to `hz/ace-8k`), the next update, whose signed-off layout is in
`final/` on `dev`. The chip taped out from `main` differs in five commits;
[Known issues](system/known-issues.md#which-chip-these-pages-describe) lists them, and firmware for it must write the
UART and SPI master `CTRL`/`CMD` registers with word stores. For each block there is a page on how it works, a specification with numbered
requirements, and a verification plan. The requirements and verification items link to each other, and the
[traceability matrix](verification/traceability.md) lists every requirement with its status. The RTL is the
reference: where these pages and `hw/rtl/` disagree, the page is wrong.

## Where to go

| If you want to | Read |
| --- | --- |
| see what is on the chip and how it boots | [System overview](system/index.md) |
| know the rules the chip must meet | [SoC specification](system/spec.md) |
| see how the blocks are wired together | [SoC top level](blocks/soc/index.md) |
| write firmware | [memory map](system/spec.md#memory-map), [boot ROM](blocks/rom_ss/index.md), the peripheral pages |
| run a simulation | [Getting started](guide/getting-started.md) |
| harden the chip | [The physical flow](guide/flow.md) |
| know what is verified | [Verification](verification/index.md) |
| know what is open | [Known issues](system/known-issues.md) |

## Blocks

| Block | RTL | Pages |
| --- | --- | --- |
| CPU subsystem | `hw/rtl/cpu_ss.sv` | [how it works](blocks/cpu_ss/index.md) · [spec](blocks/cpu_ss/spec.md) · [verification](blocks/cpu_ss/verification.md) |
| Boot ROM | `hw/rtl/rom_ss.sv` | [how it works](blocks/rom_ss/index.md) · [spec](blocks/rom_ss/spec.md) · [verification](blocks/rom_ss/verification.md) |
| RAM | `hw/rtl/ram_ss.sv` | [how it works](blocks/ram_ss/index.md) · [spec](blocks/ram_ss/spec.md) · [verification](blocks/ram_ss/verification.md) |
| Peripheral fabric | `hw/rtl/interconnect_ss.sv` | [how it works](blocks/interconnect/index.md) · [spec](blocks/interconnect/spec.md) · [verification](blocks/interconnect/verification.md) |
| UART | `hw/rtl/uart/` | [how it works](blocks/uart/index.md) · [spec](blocks/uart/spec.md) · [verification](blocks/uart/verification.md) |
| GPIO | `hw/rtl/gpio/`, `hw/rtl/io_ss.sv` | [how it works](blocks/gpio/index.md) · [spec](blocks/gpio/spec.md) · [verification](blocks/gpio/verification.md) |
| SPI master | `hw/rtl/spi_m/` | [how it works](blocks/spi_m/index.md) · [spec](blocks/spi_m/spec.md) · [verification](blocks/spi_m/verification.md) |
| QSPI | `hw/rtl/qspi/` | [how it works](blocks/qspi/index.md) · [spec](blocks/qspi/spec.md) · [verification](blocks/qspi/verification.md) |
| Clocks and resets | `hw/rtl/common/reset_controller.sv` | [how it works](blocks/reset_clock/index.md) · [spec](blocks/reset_clock/spec.md) · [verification](blocks/reset_clock/verification.md) |
| Pads and macro | `hw/pd/grouper_soc_chip_core.sv` | [how it works](blocks/chip_core/index.md) · [spec](blocks/chip_core/spec.md) · [verification](blocks/chip_core/verification.md) |
