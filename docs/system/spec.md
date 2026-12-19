---
title: "SoC specification"
---

This is the integration-level specification of GrouperSoC as branch `hz/ace-8k` builds it: Hazard3 CPU, 8 KiB RAM, the
four AHB peripherals and the 30-pad ACE slot. It covers the memory map, boot, the CPU-only reset, clocks and resets,
interrupts, debug and the pads. Each block's internal behaviour is in its own specification under
[Blocks](../blocks/soc/index.md).

Every requirement has a stable ID. A requirement that no longer applies to the Hazard3 build stays listed under
[Retired requirements](#retired-requirements) with what replaced it, so references from older documents still resolve.
The **Verified by** column is generated from the [SoC verification plan](verification.md) by `docs/tools/trace.py`.

The RTL is the reference: where this text and `hw/rtl/` disagree, the RTL wins and this page has a bug.

## Overview

GrouperSoC is a 32-bit RISC-V microcontroller for the 2026 Chipathon on GF180MCU, built by wafer.space. The
[system overview](index.md) shows how the blocks connect.

| Item | Value |
| --- | --- |
| CPU | Hazard3, RV32EMC + Zicsr + Xh3irq, single AHB port, RISC-V debug module with 2 hardware triggers |
| Clock | 10 MHz system clock; JTAG `TCK` inside the debug transport only |
| Memory | 1 KiB boot ROM window (mask ROM, 72-word image), 8 KiB SRAM on eight 1024 × 8 macros |
| Peripherals | UART, GPIO (20 pads, alternate-function mux), SPI master, QSPI |
| Debug | JTAG: RISC-V debug module (halt, resume, register access, system bus access, hart and system reset) |
| Package | ACE slot of the shared die: 1620 × 1620 µm, 30 pads |

## Boot

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-001}`GRPR-SOC-001` | On power-on reset the CPU shall fetch its first instruction from `0x0000_0000`, which is the boot ROM while the bank-switch register is 0 (its reset value). | [`V-SOC-CHK-001`](verification.md#V-SOC-CHK-001), [`V-SOC-STM-001`](verification.md#V-SOC-STM-001) |
| []{#GRPR-SOC-002}`GRPR-SOC-002` | The boot ROM shall load a program into RAM over the UART. After printing `hi\n` it accepts three commands: `W` *addr* *len* followed by *len* words (write), `R` *addr* *len* (read back *len* words), and `B` (bank switch, [`GRPR-SOC-031`](#GRPR-SOC-031)). Addresses, lengths and words are 32-bit big-endian. The baud rate is fixed when the ROM is built (`build_bootloader.sh --baud`, 19200 by default). | [`V-SOC-CHK-002`](verification.md#V-SOC-CHK-002), [`V-SOC-STM-002`](verification.md#V-SOC-STM-002) |
| []{#GRPR-SOC-031}`GRPR-SOC-031` | A store to `0x7fff_fffc` shall set the bank-switch register to bit 0 of the stored word and request a CPU-only reset ([`GRPR-SOC-032`](#GRPR-SOC-032)). The register shall keep its value across that reset; only the chip reset clears it. Reads anywhere in `0x6000_0000`–`0x7fff_ffff` return it in bit 0; stores elsewhere in that range are ignored. | [`V-SOC-CHK-003`](verification.md#V-SOC-CHK-003), [`V-SOC-STM-003`](verification.md#V-SOC-STM-003) |
| []{#GRPR-SOC-004}`GRPR-SOC-004` | After the bank switch the CPU shall restart at `0x0000_0000` and execute the loaded program from RAM, which now occupies the low half of the map. | [`V-SOC-CHK-003`](verification.md#V-SOC-CHK-003), [`V-SOC-CHK-004`](verification.md#V-SOC-CHK-004) |
| []{#GRPR-SOC-032}`GRPR-SOC-032` | A CPU-only reset — a bank switch, a debug-module `ndmreset`, or a hart reset — shall not take effect while a bus transfer is in its data phase. Once the request is seen, the CPU subsystem shall issue no new address phase; the transfer already on the bus shall complete with its own write data; then the CPU is reset. Peripherals, the bus and the bank-switch register are not reset. (Issue #44.) | [`V-SOC-CHK-012`](verification.md#V-SOC-CHK-012), [`V-SOC-CHK-013`](verification.md#V-SOC-CHK-013) |
| []{#GRPR-SOC-005}`GRPR-SOC-005` | After boot, firmware shall be able to use external serial memory through the SPI master (APS6404L PSRAM in SPI mode) and the QSPI controller (APS6404L PSRAM, N25Q NOR flash). | [`V-SOC-CHK-005`](verification.md#V-SOC-CHK-005), [`V-SOC-STM-004`](verification.md#V-SOC-STM-004) |

## Memory map

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-006}`GRPR-SOC-006` | The SoC shall decode the 32-bit address space as in the table below. | [`V-SOC-COV-001`](verification.md#V-SOC-COV-001), [`V-SOC-STM-005`](verification.md#V-SOC-STM-005) |
| []{#GRPR-SOC-033}`GRPR-SOC-033` | A ROM read beyond the end of the image (`MEM_WORDS`) shall return 0. Writes to the ROM shall complete without error and change nothing. (Issue #53.) | [`V-SOC-CHK-014`](verification.md#V-SOC-CHK-014) |
| []{#GRPR-SOC-034}`GRPR-SOC-034` | A transfer to an address in the peripheral region that no peripheral decodes shall receive the two-cycle AHB-Lite ERROR response. (Issue #32.) | [`V-SOC-CHK-015`](verification.md#V-SOC-CHK-015) |

| Range | Bank 0 (after reset) | Bank 1 (after `B`) | Decode |
| --- | --- | --- | --- |
| `0x0000_0000`–`0x3fff_ffff` | ROM | RAM | `HADDR[30] == bank` selects the ROM |
| `0x4000_0000`–`0x5fff_ffff` | RAM | ROM |  |
| `0x6000_0000`–`0x7fff_ffff` | bank-switch register | same | write at `0x7fff_fffc` only |
| `0x8000_3000`–`0x8000_3fff` | UART | same | `interconnect_ss` |
| `0x8000_4000`–`0x8000_4fff` | GPIO | same |  |
| `0x8000_5000`–`0x8000_5fff` | QSPI | same |  |
| `0x8000_6000`–`0x8000_6fff` | SPI master | same |  |
| `0x8000_7000`–`0x8000_7fff` | SPI slave | same |  |
| `0x8001_0000`–`0x8001_ffff` | external window, tied off: OKAY, reads 0 | same | `grouper_soc_top` ties it off |
| other `0x8000_0000`+ | — (two-cycle ERROR) | same | [`GRPR-SOC-034`](#GRPR-SOC-034) |

The ROM and RAM decodes are partial: the ROM index is `HADDR[9:2]` (a 1 KiB window that repeats) and the RAM index is
`HADDR[12:2]` (8 KiB, repeating). Firmware uses `ROM_BASE = 0x0000_0000`, `RAM_BASE = 0x4000_0000` and
`AHB_*_BASE` from `sw/src/config.h`.

## Bus architecture

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-007}`GRPR-SOC-007` | The CPU subsystem shall be the only bus manager. Hazard3's single AHB port carries instruction fetch, data access and the debug module's system-bus accesses; no arbitration exists outside `cpu_ss`. | [`V-SOC-CHK-006`](verification.md#V-SOC-CHK-006) |
| []{#GRPR-SOC-008}`GRPR-SOC-008` | The ROM and RAM shall be private to `cpu_ss`: decoded there and served without going through the peripheral fabric. ROM reads and RAM writes take no wait states; a RAM read in the cycle after a RAM write takes one wait state ([`GRPR-RAM-002`](../blocks/ram_ss/spec.md#GRPR-RAM-002)). | [`V-SOC-CHK-007`](verification.md#V-SOC-CHK-007) |
| []{#GRPR-SOC-009}`GRPR-SOC-009` | Peripheral transfers shall leave `cpu_ss` on an AHB-Lite manager port to `interconnect_ss`, which decodes the five peripherals and the external window and registers the response mux on `HREADY`. | [`V-SOC-CHK-008`](verification.md#V-SOC-CHK-008), [`V-SOC-CHK-016`](verification.md#V-SOC-CHK-016), [`V-SOC-STM-006`](verification.md#V-SOC-STM-006) |

## Clocks and resets

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-011}`GRPR-SOC-011` | The SoC logic shall run from one 10 MHz clock. The only other clock is JTAG `TCK`, used only inside the debug transport (`hazard3_jtag_dtm`), which carries its own synchronisers. | [`V-SOC-CHK-010`](verification.md#V-SOC-CHK-010) |
| []{#GRPR-SOC-012}`GRPR-SOC-012` | The chip reset shall assert asynchronously and be released while the system clock is stopped: `reset_controller` stops `clk_soc`, releases reset, and restarts the clock 2^`CTR_WIDTH` = 8 cycles later. The reset then fans out through the named root buffer `u_glbl_rst_buf`. | [`V-SOC-CHK-011`](verification.md#V-SOC-CHK-011), [`V-SOC-STM-007`](verification.md#V-SOC-STM-007) |
| []{#GRPR-SOC-035}`GRPR-SOC-035` | Every GPIO pad input shall pass through a 2-flop synchroniser on `clk_soc` before reaching the GPIO controller or a peripheral, unless firmware bypasses it for that pad (`GPIO_SYNC_EN_N`). | [`V-SOC-CHK-017`](verification.md#V-SOC-CHK-017) |

## Interrupts

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-036}`GRPR-SOC-036` | The peripherals shall drive Hazard3's external interrupts as level signals: `irq[0]` UART RX data, `irq[1]` UART RX error, `irq[2]` SPI slave, `irq[3]` SPI master, `irq[4]` QSPI, `irq[5]` GPIO edge on pads 16–19, `irq[6]` UART TX FIFO empty. Each is enabled through the `meiea` CSR; `irq[5:2]` also have enables in their peripheral. Every enable shall reset to 0. No timer interrupt exists. | [`V-SOC-CHK-018`](verification.md#V-SOC-CHK-018), [`V-SOC-CHK-026`](verification.md#V-SOC-CHK-026), [`V-SOC-STM-008`](verification.md#V-SOC-STM-008) |

## Debug

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-037}`GRPR-SOC-037` | The SoC shall provide RISC-V external debug over JTAG: a DTM with IDCODE `0x0000_0067` and DMI on IR `0x11`, and a debug module that can halt and resume the hart, read and write registers through abstract commands, access memory through system bus access, and request `ndmreset` and hart reset (both CPU-only, [`GRPR-SOC-032`](#GRPR-SOC-032)). Two hardware breakpoint triggers are implemented. | [`V-SOC-CHK-019`](verification.md#V-SOC-CHK-019), [`V-SOC-CHK-020`](verification.md#V-SOC-CHK-020) |

## Pads and integration

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-015}`GRPR-SOC-015` | GrouperSoC shall use the 30 pads of its ACE slot: `VDD`, `VSS`; `clk` and `rst_n` (Schmitt inputs); `uart_rx`, `jtag_tck`, `jtag_tms`, `jtag_tdi` (CMOS inputs); and 22 bidirectional pads: `uart_tx`, `jtag_tdo` and `gpio_0`–`gpio_19`. | [`V-SOC-CHK-021`](verification.md#V-SOC-CHK-021) |
| []{#GRPR-SOC-038}`GRPR-SOC-038` | Every GPIO control register shall reset to 0, so after reset every GPIO pad has its output and input buffers disabled, no pull, and the GPIO function selected. Firmware enables inputs and selects alternate functions itself. Alternate functions: SPI slave on pads 0–3 and 15, SPI master on pads 4–7, QSPI on pads 8–14 (see [GPIO](../blocks/gpio/index.md)). | [`V-SOC-CHK-022`](verification.md#V-SOC-CHK-022) |
| []{#GRPR-SOC-039}`GRPR-SOC-039` | Fixed pad controls: `uart_tx` and `jtag_tdo` are permanent outputs (`OE` = 1, input buffer off); `jtag_tck` pulls down and `jtag_tms`/`jtag_tdi` pull up, so an unconnected JTAG port stays idle; `clk`, `rst_n` and `uart_rx` have no pull. `uart_tx` idles high from reset. | [`V-SOC-CHK-023`](verification.md#V-SOC-CHK-023) |

## Physical design

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SOC-013}`GRPR-SOC-013` | Target process: GF180MCU, on the 2026 Chipathon / wafer.space shared-die shuttle. | [`V-SOC-CHK-024`](verification.md#V-SOC-CHK-024) |
| []{#GRPR-SOC-014}`GRPR-SOC-014` | The RAM shall be 8 KiB, built from eight `gf180mcu_ocd_ip_sram__sram1024x8m8wm1` macros in two banks of four byte lanes (`ram_ss`). | [`V-SOC-CHK-025`](verification.md#V-SOC-CHK-025) |
| []{#GRPR-SOC-040}`GRPR-SOC-040` | The `grouper_soc_chip_core` macro shall fit the ACE slot (1620 × 1620 µm) and sign off at 10 MHz in the `nom_tt_025C_3v30`, `min_ff_n40C_3v60` and `max_ss_125C_3v00` corners with clean DRC, LVS and antenna checks. | [`V-SOC-CHK-010`](verification.md#V-SOC-CHK-010), [`V-SOC-CHK-024`](verification.md#V-SOC-CHK-024) |

## Retired requirements

These applied to the picorv32 build and do not apply to Hazard3. They keep their IDs so older references still resolve.

| ID | Requirement | Status | Verified by |
| --- | --- | --- | --- |
| []{#GRPR-SOC-003}`GRPR-SOC-003` | Bank switch as a picorv32 PCPI custom instruction. | Retired (Hazard3): replaced by the bank-switch store, [`GRPR-SOC-031`](#GRPR-SOC-031). | Retired |
| []{#GRPR-SOC-010}`GRPR-SOC-010` | picorv32 as the default manager through a native-to-AHB wrapper, with the debug unit as a second source. | Retired (Hazard3): replaced by [`GRPR-SOC-007`](#GRPR-SOC-007). | Retired |
| []{#GRPR-SOC-016}`GRPR-SOC-016` | Area as the sum of per-block gate-equivalent estimates. | Retired: replaced by the slot and sign-off requirement [`GRPR-SOC-040`](#GRPR-SOC-040). | Retired |
| []{#GRPR-SOC-017}`GRPR-SOC-017` | A debug unit in series with the CPU's bus and RAM ports. | Retired (Hazard3): replaced by the RISC-V debug module, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-SOC-018}`GRPR-SOC-018` | The debug unit as an AHB subordinate with its own window. | Retired (Hazard3): [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-SOC-019}`GRPR-SOC-019` | CPU stall/reset/vector/retirement hooks for the debug unit. | Retired (Hazard3): [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-SOC-020}`GRPR-SOC-020` | CPU freeze by gating the native memory ready. | Retired (Hazard3): halt is a debug-module request, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-SOC-021}`GRPR-SOC-021` | Single step from the CPU's retirement indication. | Retired (Hazard3): `dcsr.step` through the debug module, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-SOC-022}`GRPR-SOC-022` | Alternate boot through the debug unit's lock and RAM load. | Retired (Hazard3): RAM can be loaded over JTAG system bus access, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-SOC-023}`GRPR-SOC-023` | The boot ROM arms or declines debug at reset. | Retired (Hazard3): no debug consent gate exists. | Retired |
| []{#GRPR-SOC-024}`GRPR-SOC-024` | Debug strap on GPIO 15 at reset. | Retired: withdrawn before Hazard3. | Retired |
| []{#GRPR-SOC-025}`GRPR-SOC-025` | Captured value of the GPIO 15 strap. | Retired: withdrawn before Hazard3. | Retired |
| []{#GRPR-SOC-026}`GRPR-SOC-026` | Firmware can revoke debug access. | Retired (Hazard3): no debug consent gate exists. | Retired |
| []{#GRPR-SOC-027}`GRPR-SOC-027` | GPIO pads 0–2 reset to the SPI slave function. | Retired (Hazard3): every pad resets to GPIO and firmware selects the SPI slave ([`GRPR-SOC-038`](#GRPR-SOC-038), [`docs/blocks/spi_s`](../blocks/spi_s/index.md)). | Retired |
| []{#GRPR-SOC-028}`GRPR-SOC-028` | GPIO pad 3 (SPI slave MISO) held off until debug lock. | Retired (Hazard3): no debug lock exists; `MISO` is driven only while the slave is selected ([`GRPR-SPIS-105`](../blocks/spi_s/spec.md#GRPR-SPIS-105)). | Retired |
| []{#GRPR-SOC-029}`GRPR-SOC-029` | Debug consent gates reset to 0. | Retired (Hazard3): no debug consent gate exists. | Retired |
| []{#GRPR-SOC-030}`GRPR-SOC-030` | Wire-level debug enable through the SPI slave. | Retired (Hazard3): JTAG is always available, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-CPU-001}`GRPR-CPU-001` | A picorv32 debug register read port. | Retired (Hazard3): abstract register access, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |
| []{#GRPR-CPU-003}`GRPR-CPU-003` | picorv32 program counter and retirement outputs for debug. | Retired (Hazard3): `dpc` through the debug module, [`GRPR-SOC-037`](#GRPR-SOC-037). | Retired |

The picorv32-era debug unit and FIFO SPI slave specifications are kept in the [archive](../archive/index.md).
