---
title: "GPIO and the pad mux"
---

`io_ss` (`hw/rtl/io_ss.sv`) owns the 20 GPIO pads. Inside it, `ahb_gpio_ctrl` (`hw/rtl/gpio/ahb_gpio_ctrl.sv`) is the
register block, and a mux lets each pad carry either GPIO or that pad's one alternate function: SPI master on pads
4–7, QSPI on pads 8–14, the SPI slave on pads 0–3 and 15. Pads 16–19 can interrupt the CPU on an edge. [Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  AHB([AHB 0x8000_4000]) --> REG[ahb_gpio_ctrl<br/>14 registers]
  REG -- "GPIO_OUT, GPIO_OE" --> MUX{per pad:<br/>GPIO_ALTSEL}
  SPIM[ahb_spi_m] -- "ss, sck, mosi (pads 4-6)" --> MUX
  QSPI[ahb_qspi] -- "sck, ce_n, sio + oe (pads 8-14)" --> MUX
  MUX -- "gpio_out, gpio_oe" --> PAD([pads 0-19])
  REG -- "IE, PU, PD, CS, SL" --> PAD
  REG -- "SYNC_EN_N" --> SYNC[grouper_soc_top<br/>2-flop synchronisers]
  PAD --> SYNC -- gpio_in --> REG
  SYNC -- "gpio_in AND ALTSEL" --> SPIM & QSPI
```

`GPIO_ALTSEL` switches only a pad's **output value and output enable** between the GPIO registers and the peripheral.
The input enable, pulls, input type and slew rate always come from the GPIO registers, whatever the pad is used for.
After reset every register is 0, so firmware that uses an alternate function does all of the following:

1. sets the pad's `GPIO_ALTSEL` bit;
2. for a pad the peripheral reads (SPI MISO on pad 7, QSPI `SIO` on 11–14), sets the pad's `GPIO_IE` bit, because the
   input buffer is off at reset;
3. optionally sets pulls or bypasses the synchroniser.

A peripheral's input from a pad in GPIO mode is forced to 0, so toggling a GPIO cannot clock a peripheral. `GPIO_IN`
always shows every pad, in either mode.

## Pad map

| Pad | Alternate function | Direction |
| --- | --- | --- |
| 0 | SPI slave `SS` | in |
| 1 | SPI slave `SCK` | in |
| 2 | SPI slave `MOSI` | in |
| 3 | SPI slave `MISO` | out; `OE` from the slave, only while selected |
| 4 | SPI master `SS` | out |
| 5 | SPI master `SCK` | out |
| 6 | SPI master `MOSI` | out |
| 7 | SPI master `MISO` | in |
| 8 | QSPI `SCK` | out |
| 9, 10 | QSPI `CE_N[0]`, `CE_N[1]` | out |
| 11–14 | QSPI `SIO[0..3]` | in/out; `OE` from QSPI |
| 15 | SPI slave `ATTN` | out |
| 16–19 | — | GPIO only, with an edge interrupt |

## Registers

Base `0x8000_4000`, decoded from `HADDR[5:2]`. Bits 19:0 map to pads 0–19, and bits 31:20 read 0. Every register
resets to 0.

| Offset | Name | Access | Function |
| --- | --- | --- | --- |
| `0x00` | `GPIO_OUT` | RW | output value in GPIO mode; bits set in `GPIO_RO_MASK` keep their value |
| `0x04` | `GPIO_IN` | RO | pad value after the synchroniser (write: ERROR) |
| `0x08` | `GPIO_OE` | RW | output enable in GPIO mode |
| `0x0C` | `GPIO_ALTSEL` | RW | 1 = alternate function drives the pad |
| `0x10` | `GPIO_RO_MASK` | RW | 1 = `GPIO_OUT` bit is locked |
| `0x14` | `GPIO_SYNC_EN_N` | RW | 1 = bypass the input synchroniser. Only for an input already synchronous to the chip clock: keep it 0 on pads 0–2 while the SPI slave is enabled and on any pad 16–19 with its edge interrupt in use, or edges can be missed or doubled |
| `0x18` | `GPIO_IE` | RW | pad input buffer enable |
| `0x1C` | `GPIO_PU` | RW | pull-up |
| `0x20` | `GPIO_PD` | RW | pull-down |
| `0x24` | `GPIO_CS` | RW | input type: 0 CMOS, 1 Schmitt |
| `0x28` | `GPIO_SL` | RW | slew: 0 fast, 1 slow |
| `0x2C` | `GPIO_IRQ_EN` | RW | pads 16–19 only: 1 = the pad's flag may interrupt |
| `0x30` | `GPIO_IRQ_POL` | RW | pads 16–19 only: 0 rising edge, 1 falling edge |
| `0x34` | `GPIO_IRQ_STATUS` | W1C | pads 16–19 only: an edge was seen |
| `0x38`–`0x3C` | — | — | reserved: read 0, write ERROR |

Byte and halfword writes change only their lanes. Reads never error, and valid accesses have no wait state. A write to
`GPIO_IN` or a reserved offset gets the two-cycle ERROR, after which the next transfer proceeds normally. IDLE and BUSY
transfers change nothing.
