::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 6. Peripherals

Offsets are from each base address. Unlisted bits read 0.

## UART (`0x8000_3000`)

`hw/rtl/uart/ahb_uart.sv`

### `0x00` CTRL

| Bits | Field | Reset |
| --- | --- | --- |
| 0 | enable | 0 |
| 1 | tx_en | 0 |
| 2 | rx_en | 0 |
| 3 | rx_resync_en | 1 |
| 4 | tx_break | 0 |
| 5, 6 | flush TX, flush RX (write only, self-clearing) |  |
| 25:16 | clk_div. Baud = clock / ((clk_div + 1) x 8) | all ones |

Write all fields together: the register is written when byte lane 0 is.

### `0x04` STATUS (read only)

0 tx_empty, 1 tx_full, 2 rx_empty, 3 rx_full, 4 tx_active, 5 frame error, 6 break. Reading clears bits 5 and 6.

### `0x08` TXDATA, `0x0C` RXDATA

Bits 7:0. Writing TXDATA when full, reading RXDATA when empty, and writing STATUS or RXDATA return a bus error.

## GPIO (`0x8000_4000`)

`hw/rtl/gpio/ahb_gpio_ctrl.sv`. One bit per pad in bits 15:0.

| Offset | Register | Access |
| --- | --- | --- |
| `0x00` | OUT | RW |
| `0x04` | IN | RO |
| `0x08` | OE | RW |
| `0x0C` | ALTSEL | RW |
| `0x10` | RO_MASK (locks pads) | RW |
| `0x14` | SYNC_EN_N (1 bypasses the input synchroniser) | RW |
| `0x18` | IE | RW |
| `0x1C`, `0x20` | PU, PD | RW |
| `0x24`, `0x28` | CS, SL | RW |

Writing IN or offsets `0x2C`–`0x3C` returns a bus error. Reset values for ALTSEL and IE are in [Integration](02-integration.md). In Lite, PU, PD, CS and SL have no effect on the pads.

## SPI master (`0x8000_6000`)

`hw/rtl/spi_m/ahb_spi_m.sv`. Modes 0 and 3 only.

| Offset | Register | Fields |
| --- | --- | --- |
| `0x00` | CTRL | CPHA 0, CPOL 1, ENABLE 3, CLKDIV 15:8, IE_COMPLETE 16, IE_ERR 17 |
| `0x04` | CMD | START 0, OPCODE 8:1, CMD_EN 9, ADDR_EN 10, ADDR_BYTES 12:11, DATA_EN 13, DIR 14, DUMMY 19:15, DATA_LEN 27:20, RX_FLUSH 28, TX_FLUSH 29 |
| `0x08` | STATUS (RO) | BUSY 0, TX_EMPTY 1, TX_FULL 2, RX_EMPTY 3, RX_FULL 4 |
| `0x0C` | IRQ_STATUS (write 1 to clear) | COMPLETE 0, UNDERRUN 1, OVERRUN 2, CFG_ERR 3, UNDERFLOW 4, OVERFLOW 5 |
| `0x10` | IRQ_EN | as IRQ_STATUS |
| `0x14` | ADDR | address phase value |
| `0x18` | DATA | write pushes 1–4 bytes; read pops one |

SCK = clock / (2 x (CLKDIV + 1)); CLKDIV resets to 1 (2.5 MHz). Writing CTRL with CPOL ≠ CPHA changes nothing, sets CFG_ERR and returns a bus error. CTRL is written only when byte lane 0 is, so use word writes. The registers alias every 32 bytes.

## SPI slave (`0x8000_7000`, not in Lite)

`hw/rtl/spi_s/ahb_spi_s.sv`

| Offset | Register | Fields |
| --- | --- | --- |
| `0x00` | CTRL | ENABLE 0 (resets to 1), SOFT_RESET 1, CPHA 2, CPOL 3 |
| `0x04` | STATUS (RO) | BUSY 0, RX_VALID 1, TX_READY 2, DEBUG_BUSY 3, RX_EMPTY 4, RX_FULL 5, TX_EMPTY 6, TX_FULL 7, RX_LEVEL 11:8 |
| `0x08` | TXDATA (WO) | pushes 1–4 bytes |
| `0x0C` | RXDATA (RO) | pops 1–4 bytes |
| `0x10` | IRQ_STATUS (write 1 to clear) | RX_VALID 0, UNDERRUN 1, OVERRUN 2, UNDERFLOW 4, OVERFLOW 5 |
| `0x14` | IRQ_EN | as IRQ_STATUS |

CPHA and CPOL are in different bit positions from the SPI master and QSPI.

## QSPI (`0x8000_5000`, not in Lite)

`hw/rtl/qspi/ahb_qspi.sv`. Modes 0 and 3 only.

| Offset | Register | Fields |
| --- | --- | --- |
| `0x00` | CTRL | CPHA 0, CPOL 1, QUAD_MODE 2, FLASH_WRITE_EN 3, IE_DONE 4, IE_ERR 5, CLKDIV 15:8 |
| `0x04` | CMD | START 0, DIR 1, ADDR_EN 2, DATA_EN 3, TARGET 4, DUMMY 15:8, OPCODE 23:16 |
| `0x08` | STATUS | BUSY 0, INIT_DONE 1, DONE 2, RX_VALID 3, CFG_ERR 4, WRITE_BLOCKED 5, ADDR_ERR 6 (2–6: write 1 to clear) |
| `0x0C` | ADDR | bits 23:0 |
| `0x10` | DATA | bits 7:0, shared between transmit and receive |
