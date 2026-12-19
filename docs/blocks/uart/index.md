---
title: "UART"
---

`hw/rtl/uart/ahb_uart.sv` is an 8N1 UART with 4-byte TX and RX FIFOs. It carries the boot image: the ROM loader
receives the program over it ([boot](../../system/index.md#a-boot-end-to-end)). It is also the console and the source of
both CPU interrupts. [Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  AHB([AHB 0x8000_3000]) --> R[registers<br/>CTRL STATUS TXDATA RXDATA]
  R --> TXF[(TX FIFO x4)] --> TX[uart_tx<br/>shift out, LSB first] --> P1([uart_tx pad])
  P2([uart_rx pad]) --> S[sync, 2 FF] --> RX[uart_rx<br/>8x oversample, centre sample] --> RXF[(RX FIFO x4)] --> R
  DIV[uart_clk_div<br/>CTRL.CLK_DIV] --> TX
  DIV --> RX
  RXF -- "rx_pending (not empty)" --> I0([Hazard3 irq 0])
  RX -- "error_pending (frame error until STATUS read)" --> I1([Hazard3 irq 1])
```

## A frame

Each character is a start bit (0), eight data bits LSB first, and a stop bit (1). The line idles high. This is `A`
(0x41):

![UART frame for 0x41](../../assets/waves/uart_frame.svg)

The bit time is 8 ticks of the divider: baud = f<sub>clk</sub> / (8 × (`CLK_DIV` + 1)). The receiver finds the start
edge, then samples each bit in the middle of its 8 ticks. With `RX_RESYNC_EN` set it re-aligns on every data edge,
which tolerates a larger baud mismatch. A frame whose start bit doesn't hold low, or whose stop bit is low, is
discarded and sets `RX_FRAME_ERROR`. A line held low through the whole frame sets `RX_BREAK` instead.

At the 10 MHz system clock, the firmware baud rate is set at build time (`--baud`, `UART_BAUD_RATE`). The simulation
legs use 625 000 baud (`CLK_DIV` = 1).

## Interrupts

`cpu_ss` takes the two level outputs:

| Hazard3 line | Signal | High while | Cleared by |
| --- | --- | --- | --- |
| `irq[0]` | `rx_pending` | the RX FIFO holds a byte | reading `RXDATA` until empty |
| `irq[1]` | `error_pending` | a framing error, break or RX overrun has been seen | reading `STATUS` |
| `irq[6]` | `tx_empty_pending` | the TX FIFO is empty, so also whenever the UART is idle | writing `TXDATA`, or masking the source |

Firmware enables each line through the `meiea` CSR (`set_irq_mask()`), and the handler in
`sw/src/irq_vec_rv32e.S` drains the FIFO. The pulse outputs `rx_irq` and `rx_error_irq` still exist for the block
bench but are not connected in the SoC. There is no TX interrupt: firmware polls `STATUS.TX_FULL`.

## Registers

| Offset | Register | Fields |
| --- | --- | --- |
| `0x00` | `CTRL` | `ENABLE`[0], `TX_EN`[1], `RX_EN`[2], `RX_RESYNC_EN`[3], `TX_BREAK`[4], `FLUSH_TX`[5], `FLUSH_RX`[6] (one-shot), `CLK_DIV`[25:16] |
| `0x04` | `STATUS` | `TX_EMPTY`[0], `TX_FULL`[1], `RX_EMPTY`[2], `RX_FULL`[3], `TX_ACTIVE`[4], `RX_FRAME_ERROR`[5], `RX_BREAK`[6], `RX_OVERRUN`[7] (a received byte was dropped because the RX FIFO was full); a read clears bits 5–7 |
| `0x08` | `TXDATA` | write a byte into the TX FIFO; a write while full gets an ERROR response |
| `0x0C` | `RXDATA` | pop a byte; a read while empty gets an ERROR response |

The full behaviour, including the known limitations (`L1`–`L6`), is in the [specification](spec.md).
