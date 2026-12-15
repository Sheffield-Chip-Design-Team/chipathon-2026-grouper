---
title: "QSPI controller"
---

`hw/rtl/qspi/ahb_qspi.sv` (register wrapper) and `hw/rtl/qspi/qspi.sv` (transaction engine) run single-bit SPI or
four-bit QPI transactions with an arbitrary opcode. There are two chip selects, one for an APS6404L PSRAM and one for a
N25Q NOR flash. The pins reach pads 8–14 through the [GPIO mux](../gpio/index.md).
[Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  AHB([AHB 0x8000_5000]) --> R[ahb_qspi<br/>CTRL CMD STATUS ADDR DATA]
  R -- "START checks:<br/>busy, mode, address, write-protect" --> E[qspi.sv engine<br/>CMD > ADDR > DUMMY > DATA]
  E -- "sck (pad 8)" --> P([pads])
  E -- "ce_n[0] PSRAM (pad 9), ce_n[1] NOR (pad 10)" --> P
  E <-- "sio[3:0] + oe (pads 11-14)" --> P
  E -- "read byte" --> R
  R -. irq: not connected in this SoC .-> X(( ))
```

## A transaction

One `START` runs one transaction: an opcode, then optionally a 24-bit address, `DUMMY` cycles and **one data byte**
through `DATA`. Larger transfers are a sequence of transactions.

| Phase | Enabled by | Width |
| --- | --- | --- |
| command | always | `OPCODE`, 8 bits |
| address | `ADDR_EN` | `ADDR[23:0]`, 24 bits |
| dummy | `DUMMY` ≠ 0 | `DUMMY` SCK cycles |
| data | `DATA_EN` | 8 bits; `DIR` 0 sends `DATA`, 1 receives into `DATA` |

With `QUAD_MODE` = 0 data goes out on `SIO0` and comes back on `SIO1`, one bit per SCK. With `QUAD_MODE` = 1 every
phase uses `SIO[3:0]`, four bits per SCK. `TARGET` picks the chip select: 0 the PSRAM (`CE_N[0]`), 1 the NOR flash
(`CE_N[1]`). SCK runs at f<sub>clk</sub> / (2 × (`CLKDIV` + 1)), 5 MHz at the reset value. Between transactions chip
select stays high for at least one full SCK period.

## Checks at START

`START` is refused, and the reason recorded in `STATUS`, when:

| Condition | Flag |
| --- | --- |
| a transaction is already running | `CFG_ERR` |
| `CPOL` ≠ `CPHA` (only modes 0 and 3) | `CFG_ERR` |
| PSRAM target with `ADDR_EN` and `ADDR[23]` set (the APS6404L has 23 address bits) | `ADDR_ERR` |
| NOR target, data phase writing, `FLASH_WRITE_EN` clear | `WRITE_BLOCKED` |

A `CTRL` write while busy is ignored and sets `CFG_ERR`. A malformed bus access gets the two-cycle AHB ERROR: a
misaligned halfword or word, or an offset past `DATA`.

## PSRAM bring-up

The APS6404L powers up in single-bit SPI mode. Firmware sends the bare opcode `0x35` (Enter Quad Mode) to the PSRAM
with `QUAD_MODE` = 0 and no address or data. When that transaction completes, `STATUS.INIT_DONE` sets and firmware
switches to `QUAD_MODE` = 1. `sw/tests/test_qspi.c` follows this sequence.

## Registers

| Offset | Register | Fields |
| --- | --- | --- |
| `0x00` | `CTRL` | `CPHA`[0], `CPOL`[1], `QUAD_MODE`[2], `FLASH_WRITE_EN`[3], `IE_DONE`[4], `IE_ERR`[5], `CLKDIV`[15:8]; reset 0 |
| `0x04` | `CMD` | `START`[0] (reads 0), `DIR`[1], `ADDR_EN`[2], `DATA_EN`[3], `TARGET`[4], `DUMMY`[15:8], `OPCODE`[23:16] |
| `0x08` | `STATUS` | `BUSY`[0], `INIT_DONE`[1], `DONE`[2], `RX_VALID`[3], `CFG_ERR`[4], `WRITE_BLOCKED`[5], `ADDR_ERR`[6]; bits 2–6 write-1-to-clear |
| `0x0C` | `ADDR` | `ADDR`[23:0] |
| `0x10` | `DATA` | `DATA`[7:0]: the byte to send, replaced by the received byte when a read completes |

The `irq` output combines `DONE` & `IE_DONE` with the error flags & `IE_ERR`, but `cpu_ss` has no spare line for it,
so firmware polls `STATUS`.
