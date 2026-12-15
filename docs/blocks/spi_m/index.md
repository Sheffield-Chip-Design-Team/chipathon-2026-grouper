---
title: "SPI master"
---

`hw/rtl/spi_m/ahb_spi_m.sv` is a single-bit SPI master, mode 0 or 3, built for APS6404L-style memories: an optional
opcode, an address, dummy cycles and a data phase, all described by one `CMD` write. Its pins reach pads 4–7 through
the [GPIO mux](../gpio/index.md). [Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  AHB([AHB 0x8000_6000]) --> REGS[registers<br/>CTRL CMD STATUS IRQ ADDR]
  AHB -- "DATA write: 1-4 lanes" --> PUSH[lane serialiser] --> TXF[(TX FIFO x4)]
  RXF[(RX FIFO x4)] -- "DATA read" --> AHB
  REGS --> ENG[transaction engine<br/>CMD > ADDR > DUMMY > DATA]
  TXF --> ENG
  ENG --> RXF
  ENG -- "sck, mosi, ss" --> PADS([pads 5, 6, 4])
  PADS2([pad 7]) -- miso --> ENG
  REGS -. irq: not connected in this SoC .-> X(( ))
```

## A transaction

Firmware enables the block and sets the mode and divider in `CTRL`. It writes the device address to `ADDR`, pushes
write data into `DATA`, then writes `CMD` with `START`:

| Phase | Enabled by | Length | Source |
| --- | --- | --- | --- |
| command | `CMD_EN` | 8 SCK | `OPCODE` |
| address | `ADDR_EN` | 8 × (`ADDR_BYTES` + 1) SCK | `ADDR`, MSB first |
| dummy | `DUMMY` ≠ 0 | `DUMMY` SCK | — |
| data | `DATA_EN` | 8 × (`DATA_LEN` + 1) SCK | TX FIFO (`DIR` = 0) or RX FIFO (`DIR` = 1) |

`SS` stays low for the whole transfer and rises after it. SCK runs at f<sub>clk</sub> / (2 × (`CLKDIV` + 1)): 2.5 MHz
at the reset value, 5 MHz at most. The FIFOs are 4 bytes deep, so a longer data phase is normal. If the TX FIFO runs
dry, SCK stops at a byte boundary with `SS` held low and `UNDERRUN` set, and the transfer resumes when firmware pushes
more. `STATUS.BUSY` and `IRQ_STATUS.TXN_COMPLETE` report completion.

## Word stores

A `DATA` store pushes one byte per byte lane, low lane first, so `sw 0xDDCCBBAA` sends `AA BB CC DD`. The FIFO takes
one byte per cycle, so the store's data phase pushes one lane per cycle and holds `HREADYOUT` low until the last one.
A word store costs 3 wait states. This trace is from the `sw_reset_inflight` run (job 10393):

![A word store pushes four bytes in its own data phase](../../assets/waves/spi_m_word_push.svg)

If the FIFO fills part-way through, the transfer ends in that cycle instead of waiting for the wire: the lanes not
yet pushed are dropped and `IRQ_STATUS.OVERFLOW` is set. Stalling on the device would deadlock the SoC, because the
CPU is the only manager and could never run the code that drains the FIFO.

![A word store meets a FIFO with room for two bytes](../../assets/waves/spi_m_word_overflow.svg)

Before issue #45 was fixed, the lanes were pushed by a separate state machine after the transfer had completed. A
following IDLE could then stall behind it, and a CPU reset straight after the store pushed zeros instead of the data
(see [cpu_ss](../cpu_ss/index.md#reset-waits-for-the-bus)). Now every lane is pushed or dropped before the transfer
completes.

## Registers

| Offset | Register | Summary |
| --- | --- | --- |
| `0x00` | `CTRL` | `CPHA`[0], `CPOL`[1], `ENABLE`[3], `CLKDIV`[15:8], `IE_COMPLETE`[16], `IE_ERR`[17]; reset `0x0000_0100` |
| `0x04` | `CMD` | `START`[0], `OPCODE`[8:1], `CMD_EN`[9], `ADDR_EN`[10], `ADDR_BYTES`[12:11], `DATA_EN`[13], `DIR`[14], `DUMMY`[19:15], `DATA_LEN`[27:20], `RX_FLUSH`[28], `TX_FLUSH`[29] |
| `0x08` | `STATUS` | `BUSY`, `TX_EMPTY`, `TX_FULL`, `RX_EMPTY`, `RX_FULL`; reset `0x0A` |
| `0x0C` | `IRQ_STATUS` | W1C: `TXN_COMPLETE`, `UNDERRUN`, `OVERRUN`, `CFG_ERR`, `UNDERFLOW`, `OVERFLOW` |
| `0x10` | `IRQ_EN` | per-source enables, same bits |
| `0x14` | `ADDR` | address-phase payload |
| `0x18` | `DATA` | write: push 1–4 bytes; read: pop one byte |

Full field descriptions are in the [specification](spec.md#register-map). `CPOL` ≠ `CPHA` is refused with an ERROR
response, and a `CTRL` write while busy is ignored and sets `CFG_ERR`. The `irq` output exists, but `cpu_ss` has no
spare interrupt line for it, so firmware polls.
