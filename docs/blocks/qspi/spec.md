---
title: "QSPI specification"
---

Block requirements for `hw/rtl/qspi/ahb_qspi.sv` and `qspi.sv`. See [how it works](index.md) for the register map.

## Interface

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-QSPI-001}`GRPR-QSPI-001` | The block shall be an AHB-Lite subordinate at `0x8000_5000` with the five registers in [the register table](index.md#registers). Aligned byte, halfword and word accesses are valid. A misaligned access, an access past `DATA` or a wider `HSIZE` shall receive the two-cycle ERROR response and change nothing. | [`V-QSPI-CHK-017`](verification.md#V-QSPI-CHK-017), [`V-QSPI-DIR-001`](verification.md#V-QSPI-DIR-001) |
| []{#GRPR-QSPI-015}`GRPR-QSPI-015` | `STATUS` shall report `BUSY`, `INIT_DONE`, `DONE`, `RX_VALID`, `CFG_ERR`, `WRITE_BLOCKED` and `ADDR_ERR` at bits 0–6. Bits 2–6 are cleared by writing 1, and a hardware event in the same cycle wins over the clear. | [`V-QSPI-DIR-006`](verification.md#V-QSPI-DIR-006) |

## Transactions

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-QSPI-008}`GRPR-QSPI-008` | Writing `CMD` with `START` shall run one transaction: the 8-bit `OPCODE`, then the 24-bit `ADDR` if `ADDR_EN`, then `DUMMY` SCK cycles, then one data byte if `DATA_EN`, sent from `DATA` (`DIR` = 0) or received into `DATA` (`DIR` = 1). | [`V-QSPI-COV-004`](verification.md#V-QSPI-COV-004), [`V-QSPI-DIR-003`](verification.md#V-QSPI-DIR-003) |
| []{#GRPR-QSPI-007}`GRPR-QSPI-007` | Both single-bit SPI and four-bit QPI transactions shall be supported. | [`V-QSPI-DIR-004`](verification.md#V-QSPI-DIR-004), [`V-QSPI-DIR-005`](verification.md#V-QSPI-DIR-005) |
| []{#GRPR-QSPI-010}`GRPR-QSPI-010` | `CTRL.QUAD_MODE` shall select the width for a whole transaction: 0 sends on `SIO0` and receives on `SIO1`; 1 uses `SIO[3:0]` for every phase. | [`V-QSPI-DIR-004`](verification.md#V-QSPI-DIR-004), [`V-QSPI-DIR-005`](verification.md#V-QSPI-DIR-005) |
| []{#GRPR-QSPI-004}`GRPR-QSPI-004` | Firmware shall be able to start the PSRAM in single-bit SPI mode and switch it to QPI, after which normal transfers use four bits. | [`V-QSPI-CHK-016`](verification.md#V-QSPI-CHK-016), [`V-QSPI-DIR-002`](verification.md#V-QSPI-DIR-002) |
| []{#GRPR-QSPI-013}`GRPR-QSPI-013` | The dummy-cycle count shall be programmable from 0 to 255. | [`V-QSPI-DIR-003`](verification.md#V-QSPI-DIR-003), [`V-QSPI-DIR-004`](verification.md#V-QSPI-DIR-004) |
| []{#GRPR-QSPI-024}`GRPR-QSPI-024` | `CMD.TARGET` shall select the chip select for the transaction: 0 drives `CE_N[0]` (PSRAM), 1 drives `CE_N[1]` (NOR). Only one is low at a time, and both are high when idle. | [`V-QSPI-DIR-007`](verification.md#V-QSPI-DIR-007) |
| []{#GRPR-QSPI-025}`GRPR-QSPI-025` | Between two transactions, chip select shall stay high for at least one full SCK period. | [`V-QSPI-DIR-009`](verification.md#V-QSPI-DIR-009) |

## Clocking and modes

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-QSPI-009}`GRPR-QSPI-009` | SCK shall be f<sub>clk</sub> / (2 × (`CLKDIV` + 1)), in SPI mode 0 or 3. A `START` with `CPOL` ≠ `CPHA` shall be refused and set `CFG_ERR`. | [`V-QSPI-DIR-005`](verification.md#V-QSPI-DIR-005), [`V-QSPI-DIR-008`](verification.md#V-QSPI-DIR-008) |
| []{#GRPR-QSPI-022}`GRPR-QSPI-022` | `CTRL` shall reset to 0: mode 0, single-bit, writes to the NOR blocked, interrupts off, SCK = f<sub>clk</sub>/2 (5 MHz). | [`V-QSPI-DIR-001`](verification.md#V-QSPI-DIR-001) |
| []{#GRPR-QSPI-026}`GRPR-QSPI-026` | A `CTRL` write while a transaction runs, or a `START` while one runs, shall be ignored and set `CFG_ERR`. Descriptor fields of `CMD` may be written while busy. | [`V-QSPI-DIR-006`](verification.md#V-QSPI-DIR-006) |

## Devices

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-QSPI-003}`GRPR-QSPI-003` | The block shall be able to drive an APS6404L PSRAM: single-bit SPI after power-up, then QPI after `0x35`. | [`V-QSPI-CHK-016`](verification.md#V-QSPI-CHK-016), [`V-QSPI-DIR-002`](verification.md#V-QSPI-DIR-002) |
| []{#GRPR-QSPI-014}`GRPR-QSPI-014` | For the PSRAM (8 MB, 23-bit byte address), a `START` with `ADDR_EN` and `ADDR[23]` set shall be refused and set `ADDR_ERR`. | [`V-QSPI-DIR-008`](verification.md#V-QSPI-DIR-008) |
| []{#GRPR-QSPI-027}`GRPR-QSPI-027` | `STATUS.INIT_DONE` shall set when a bare `0x35` (no address, no data) to the PSRAM in single-bit mode completes, and stay set until reset. | [`V-QSPI-DIR-002`](verification.md#V-QSPI-DIR-002) |
| []{#GRPR-QSPI-002}`GRPR-QSPI-002` | The block shall be able to read a N25Q032A NOR flash in single-bit and quad modes. | [`V-QSPI-CHK-018`](verification.md#V-QSPI-CHK-018) |
| []{#GRPR-QSPI-012}`GRPR-QSPI-012` | A NOR transaction with a writing data phase shall be refused and set `WRITE_BLOCKED` unless `CTRL.FLASH_WRITE_EN` is set. | [`V-QSPI-DIR-007`](verification.md#V-QSPI-DIR-007) |
| []{#GRPR-QSPI-006}`GRPR-QSPI-006` | Firmware shall be able to use the PSRAM as storage after the UART boot completes. | [`V-QSPI-CHK-016`](verification.md#V-QSPI-CHK-016) |

## Clock, reset and CDC

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-QSPI-016}`GRPR-QSPI-016` | The register block and the engine shall run on `HCLK`; SCK is derived from it. | [`V-QSPI-CHK-020`](verification.md#V-QSPI-CHK-020) |
| []{#GRPR-QSPI-017}`GRPR-QSPI-017` | The block shall use the active-low `HRESETn`, asserted asynchronously and released synchronously. | [`V-QSPI-CHK-020`](verification.md#V-QSPI-CHK-020) |
| []{#GRPR-QSPI-018}`GRPR-QSPI-018` | Input synchronisation of `SIO` shall be provided by the GPIO pad synchronisers ([`GRPR-GPIO-001`](../gpio/spec.md#GRPR-GPIO-001)), not inside the block. | [`V-QSPI-CHK-020`](verification.md#V-QSPI-CHK-020) |
| []{#GRPR-QSPI-021}`GRPR-QSPI-021` | PSRAM initialisation (the single `0x35` transaction) shall take under 1 ms at the reset SCK rate. | [`V-QSPI-CHK-019`](verification.md#V-QSPI-CHK-019) |

## Retired requirements

| ID | Requirement | Status | Verified by |
| --- | --- | --- | --- |
| []{#GRPR-QSPI-005}`GRPR-QSPI-005` | Boot directly from NOR flash, bypassing the UART loader. | Retired: the boot ROM loads only over the UART; there is no execute-in-place. | Retired |
| []{#GRPR-QSPI-011}`GRPR-QSPI-011` | Fixed fast-transaction command variants selected by `FAST_TXN_EN`. | Retired: replaced by arbitrary opcodes in `CMD` ([`GRPR-QSPI-008`](#GRPR-QSPI-008)). | Retired |
| []{#GRPR-QSPI-019}`GRPR-QSPI-019` | QPI clock target 16 MHz. | Retired: SCK is at most f<sub>clk</sub>/2 = 5 MHz with the 10 MHz system clock. | Retired |
| []{#GRPR-QSPI-020}`GRPR-QSPI-020` | A raw link-bandwidth figure derived from [`GRPR-QSPI-019`](#GRPR-QSPI-019). | Retired with [`GRPR-QSPI-019`](#GRPR-QSPI-019). | Retired |
| []{#GRPR-QSPI-023}`GRPR-QSPI-023` | A reduced SCK (~500 kHz) at start-up. | Retired: `CLKDIV` resets to 0 (5 MHz, [`GRPR-QSPI-022`](#GRPR-QSPI-022)), within the APS6404L's SPI-mode limit; to be confirmed with the block owner. | Retired |
