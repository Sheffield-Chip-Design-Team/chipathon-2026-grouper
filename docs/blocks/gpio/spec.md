---
title: "GPIO specification"
---

Block requirements for `hw/rtl/gpio/ahb_gpio_ctrl.sv` and `hw/rtl/io_ss.sv` as `hz/ace-8k` builds them: 20 pads,
every register resetting to 0. See [how it works](index.md) for the register map and pad map.

## Interface and registers

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-GPIO-002}`GRPR-GPIO-002` | The block shall be an AHB-Lite subordinate at `0x8000_4000`, decoding its registers from `HADDR[5:2]` as in [the register table](index.md#registers). | [`V-GPIO-DIR-002`](verification.md#V-GPIO-DIR-002), [`V-GPIO-DIR-003`](verification.md#V-GPIO-DIR-003), [`V-GPIO-STM-002`](verification.md#V-GPIO-STM-002) |
| []{#GRPR-GPIO-009}`GRPR-GPIO-009` | Byte, halfword and word writes shall be supported; a write shall change only the byte lanes it selects. | [`V-GPIO-DIR-005`](verification.md#V-GPIO-DIR-005) |
| []{#GRPR-GPIO-004}`GRPR-GPIO-004` | `GPIO_IN` shall show every pad's input at all times, whatever `GPIO_ALTSEL` and `GPIO_OE` say. No read, of any offset, shall raise an error. Reserved offsets read 0. | [`V-GPIO-DIR-004`](verification.md#V-GPIO-DIR-004) |
| []{#GRPR-GPIO-005}`GRPR-GPIO-005` | `GPIO_OUT` and `GPIO_OE` shall drive the value and output enable of every pad in GPIO mode. | [`V-GPIO-STM-002`](verification.md#V-GPIO-STM-002), [`V-GPIO-STM-003`](verification.md#V-GPIO-STM-003) |
| []{#GRPR-GPIO-006}`GRPR-GPIO-006` | `GPIO_IE`, `GPIO_PU`, `GPIO_PD`, `GPIO_CS` and `GPIO_SL` shall drive the pad cell's input enable, pull-up, pull-down, input type and slew rate, in both GPIO and alternate-function mode. | [`V-GPIO-CHK-003`](verification.md#V-GPIO-CHK-003), [`V-GPIO-STM-002`](verification.md#V-GPIO-STM-002) |
| []{#GRPR-GPIO-007}`GRPR-GPIO-007` | A write to `GPIO_OUT` shall not change any bit set in `GPIO_RO_MASK`; the other written bits change normally. | [`V-GPIO-DIR-006`](verification.md#V-GPIO-DIR-006) |
| []{#GRPR-GPIO-008}`GRPR-GPIO-008` | A write to `GPIO_IN` or to a reserved offset shall change nothing and receive the error response of [`GRPR-GPIO-010`](#GRPR-GPIO-010). | [`V-GPIO-DIR-007`](verification.md#V-GPIO-DIR-007) |
| []{#GRPR-GPIO-010}`GRPR-GPIO-010` | Errors shall use the AHB-Lite two-cycle response: `HRESP` high for two cycles, `HREADYOUT` low on the first and high on the second. | [`V-GPIO-CHK-002`](verification.md#V-GPIO-CHK-002), [`V-GPIO-DIR-007`](verification.md#V-GPIO-DIR-007) |
| []{#GRPR-GPIO-017}`GRPR-GPIO-017` | Only NONSEQ and SEQ transfers shall be acted on; IDLE and BUSY receive a zero-wait OKAY and change nothing. (Issue #33.) | [`V-GPIO-CHK-002`](verification.md#V-GPIO-CHK-002), [`V-GPIO-DIR-008`](verification.md#V-GPIO-DIR-008) |
| []{#GRPR-GPIO-018}`GRPR-GPIO-018` | Every register shall reset to 0. | [`V-GPIO-DIR-001`](verification.md#V-GPIO-DIR-001), [`V-GPIO-STM-002`](verification.md#V-GPIO-STM-002) |

## Edge interrupts

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-GPIO-021}`GRPR-GPIO-021` | Pads 16–19 shall each have an enable, a polarity and a flag in `GPIO_IRQ_EN`, `GPIO_IRQ_POL` and `GPIO_IRQ_STATUS`. The other bits read 0 and ignore writes. | [`V-GPIO-CHK-008`](verification.md#V-GPIO-CHK-008), [`V-GPIO-DIR-009`](verification.md#V-GPIO-DIR-009) |
| []{#GRPR-GPIO-022}`GRPR-GPIO-022` | A flag shall set on the pad's chosen edge (0 rising, 1 falling) whether or not it is enabled, and clear only when software writes 1 to it. An edge in the same cycle as the clear shall win. Changing the polarity is not an edge. | [`V-GPIO-CHK-008`](verification.md#V-GPIO-CHK-008), [`V-GPIO-DIR-009`](verification.md#V-GPIO-DIR-009) |
| []{#GRPR-GPIO-023}`GRPR-GPIO-023` | `irq` shall be high exactly while an enabled pad's flag is set, so it cannot rise after reset until software enables a pad. | [`V-GPIO-CHK-008`](verification.md#V-GPIO-CHK-008), [`V-GPIO-DIR-009`](verification.md#V-GPIO-DIR-009) |

## Pad mux

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-GPIO-003}`GRPR-GPIO-003` | `io_ss` shall route each of the 20 pads' output value and output enable from either the GPIO registers or the pad's single alternate function in [the pad map](index.md#pad-map), selected per pad by `GPIO_ALTSEL`. | [`V-GPIO-CHK-003`](verification.md#V-GPIO-CHK-003), [`V-GPIO-COV-001`](verification.md#V-GPIO-COV-001), [`V-GPIO-STM-003`](verification.md#V-GPIO-STM-003) |
| []{#GRPR-GPIO-019}`GRPR-GPIO-019` | A peripheral's pad input shall be the pad's input ANDed with its `GPIO_ALTSEL` bit, so a pad in GPIO mode presents 0 to the peripheral. | [`V-GPIO-CHK-004`](verification.md#V-GPIO-CHK-004) |
| []{#GRPR-GPIO-001}`GRPR-GPIO-001` | Each pad input shall pass through a 2-flop synchroniser, bypassed per pad by `GPIO_SYNC_EN_N` (implemented in `grouper_soc_top`, [`GRPR-CRG-005`](../reset_clock/spec.md#GRPR-CRG-005)). | [`V-GPIO-CHK-001`](verification.md#V-GPIO-CHK-001), [`V-GPIO-STM-001`](verification.md#V-GPIO-STM-001) |
| []{#GRPR-GPIO-015}`GRPR-GPIO-015` | The mux shall be combinational: a pad in alternate-function mode adds no clock cycles between the peripheral and the pad. | [`V-GPIO-CHK-005`](verification.md#V-GPIO-CHK-005) |

## Timing, clock and reset

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-GPIO-013}`GRPR-GPIO-013` | Register reads and valid writes shall complete with zero wait states. | [`V-GPIO-CHK-002`](verification.md#V-GPIO-CHK-002), [`V-GPIO-DIR-008`](verification.md#V-GPIO-DIR-008) |
| []{#GRPR-GPIO-014}`GRPR-GPIO-014` | An errored write shall cost exactly one wait state (the first ERROR cycle). | [`V-GPIO-DIR-007`](verification.md#V-GPIO-DIR-007) |
| []{#GRPR-GPIO-011}`GRPR-GPIO-011` | The block shall use one clock, `HCLK`. | [`V-GPIO-CHK-006`](verification.md#V-GPIO-CHK-006) |
| []{#GRPR-GPIO-012}`GRPR-GPIO-012` | The block shall use the active-low `HRESETn`, asserted asynchronously and released synchronously. | [`V-GPIO-CHK-006`](verification.md#V-GPIO-CHK-006) |
| []{#GRPR-GPIO-020}`GRPR-GPIO-020` | `io_ss` shall fail elaboration unless 16 ≤ `NUM_GPIO` ≤ 32. The SoC builds 20. | [`V-GPIO-CHK-007`](verification.md#V-GPIO-CHK-007) |

## Retired requirements

| ID | Requirement | Status | Verified by |
| --- | --- | --- | --- |
| []{#GRPR-GPIO-016}`GRPR-GPIO-016` | Hardware gate on pad 3's output enable for the SPI slave's MISO. | Retired (Hazard3): no debug lock exists. The register SPI slave drives pad 3 only while selected ([`GRPR-SPIS-105`](../spi_s/spec.md#GRPR-SPIS-105)), with `ALTSEL` set. | Retired |
