::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 2. Integration

## Top level

`hw/rtl/grouper_soc_top.sv`, parameter `NUM_GPIO` (must be 16).

| Signal | Direction | Description |
| --- | --- | --- |
| `clk` | input | System clock. Firmware assumes 10 MHz |
| `async_rst_n` | input | Asynchronous reset, active low |
| `uart_tx` | output | UART transmit |
| `uart_rx` | input | UART receive |
| `gpio_in[15:0]` | input | Pad input values |
| `gpio_out[15:0]` | output | Pad output values |
| `gpio_oe[15:0]` | output | Output enable |
| `gpio_ie[15:0]` | output | Input buffer enable |
| `gpio_cs[15:0]` | output | Input type: 0 CMOS, 1 Schmitt |
| `gpio_sl[15:0]` | output | Slew: 0 fast, 1 slow |
| `gpio_pu[15:0]`, `gpio_pd[15:0]` | output | Pull-up, pull-down |

The hardened macro, `hw/pd/grouper_soc_chip_core.sv`, flattens these into one port per pad line to match the integration DEF in `hw/pd/integration/A12/`.

## Pad alternate functions

`hw/rtl/io_ss.sv`. A pad uses its alternate function when its `GPIO_ALTSEL` bit is set.

| Pad | Function | Pad | Function |
| --- | --- | --- | --- |
| 0 | SPI slave SS | 8 | QSPI SCK |
| 1 | SPI slave SCK | 9 | QSPI CE0 |
| 2 | SPI slave MOSI | 10 | QSPI CE1 |
| 3 | SPI slave MISO (drives only during a debug lock) | 11 | QSPI SIO0 |
| 4 | SPI master CS | 12 | QSPI SIO1 |
| 5 | SPI master SCK | 13 | QSPI SIO2 |
| 6 | SPI master MOSI | 14 | QSPI SIO3 |
| 7 | SPI master MISO | 15 | none |

| Reset value | Full | Lite |
| --- | --- | --- |
| `GPIO_ALTSEL` | `0x000F` (SPI slave) | `0x00F0` (SPI master) |
| `GPIO_IE` | `0x0007` | `0x0080` |
