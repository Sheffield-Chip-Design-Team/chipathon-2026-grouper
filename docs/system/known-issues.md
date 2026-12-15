---
title: "Known issues"
---

Status on 15 December 2026. Issue numbers refer to the GitHub tracker.

## Which chip these pages describe

There are two versions of the RTL, and they differ in five commits:

|  | Branch | Layout |
| --- | --- | --- |
| **Taped out** | `main`, the RTL of `work/tapeout-int` | `final/` on `main`: run `ace_hz_int_signoff`, signed off |
| **Next update** | `dev` (RTL identical to `hz/ace-8k`) | `final/` on `dev`: run `ace_hz_hzfix_signoff`, signed off (`reports/ace_hz_hzfix_15_12_2026/NOTES.md`) |

See [Physical status](../blocks/chip_core/index.md#physical-status) for both. These pages describe `dev` and
`hz/ace-8k`. Where the taped-out chip behaves differently, the page says so in a
**Taped-out chip** note, and the table below lists every difference. The RTL is still the reference: where a page and
`hw/rtl/` on a branch disagree, the page is wrong.

### Firmware for the taped-out chip

| Block | On the taped-out chip | What firmware must do | Fixed in `hz/ace-8k` by |
| --- | --- | --- | --- |
| UART `CTRL` (`L1`) | A write is taken only if it covers byte lane 0, and then it loads **every** field from `HWDATA`. A byte or halfword write to `CTRL` clobbers `CLK_DIV`; a write that misses lane 0 does nothing. | Write `CTRL` with a 32-bit store only. | `55fc6e9`, [`L1`](../blocks/uart/spec.md#known-limitations) |
| UART RX overrun (`L3`) | A byte that arrives while `RX_FULL` is set overwrites the **oldest unread** byte, `rx_irq` still pulses, and nothing records it. There is no `STATUS.RX_OVERRUN` (bit 7 reads 0). | Drain the RX FIFO before it fills: it is 4 bytes deep, about 4 character times. | `8600931`, [`GRPR-UART-031`](../blocks/uart/spec.md#GRPR-UART-031) |
| SPI master `CTRL` and `CMD` (SPIM-ISSUE-033) | Same pattern as UART `L1`: a write is taken only if it covers byte lane 0, and then loads every field from `HWDATA`. | Write `CTRL` and `CMD` with 32-bit stores only. | `e118fa2`, [`GRPR-SPIM-026`](../blocks/spi_m/spec.md#GRPR-SPIM-026) |

The firmware in `sw/` already uses word stores for these registers.

### Different implementation, same guarantee

| Block | On the taped-out chip | On `hz/ace-8k` |
| --- | --- | --- |
| `cpu_ss`, CPU-only reset (#44) | `79da55c` and `911b7b1`. The reset request is registered and applied only at an edge where the bus is IDLE. While it is pending, ROM and RAM reads get wait states. A peripheral data phase still on the bus when the reset lands is finished by `cpu_ss` itself, with `HWDATA` held, and the CPU stays in reset until it completes. Checked with the `cpu_ss` formal harness. | `052a550` and `62d516d`: see [Reset waits for the bus](../blocks/cpu_ss/index.md#reset-waits-for-the-bus). |
| SPI master `DATA` push (#45) | `742f4f1`. A store that meets a full TX FIFO drops its remaining lanes in that cycle and sets `OVERFLOW`. A store retires with at most one lane still to push, which goes in the next cycle; a pipelined `DATA` store behind it is held for that one cycle. | `052a550`: every lane is pushed or dropped inside the store's own data phase ([`GRPR-SPIM-024`](../blocks/spi_m/spec.md#GRPR-SPIM-024)). |

In both cases a peripheral transfer is never lost or held, and firmware needs nothing special. The tests that cover the
`hz/ace-8k` versions (`sw_reset_inflight`, `test_word_push_meets_full_fifo`) are on that branch only.

## Fixed on the taped-out chip

| Issue | Block | Summary | Fix |
| --- | --- | --- | --- |
| #44 | cpu_ss | A CPU-only reset (bank switch, `ndmreset`, hart reset) cut off a peripheral transfer in its data phase. | `79da55c`, `911b7b1` (above). |
| #45 | spi_m | A word store into a full TX FIFO was held, not dropped, and stalled later transfers, IDLE included. | `742f4f1` (above). |
| #53 | rom_ss | With `MEM_WORDS` not a power of two, a ROM read past the image indexed beyond the array. | An index ≥ `MEM_WORDS` returns 0 ([`GRPR-ROM-003`](../blocks/rom_ss/spec.md#GRPR-ROM-003)). |
| #38 | gpio | `GPIO_IE` reset to `0x0007` against a spec of 0. | Every GPIO register resets to 0 ([`GRPR-GPIO-018`](../blocks/gpio/spec.md#GRPR-GPIO-018)). |
| #50 | software | The committed boot ROM image predated the 8 KiB RAM. | `06395e4`: `sw/boot/boot.vmem` rebuilt for 8 KiB (md5 `1263d5cc…`). |
| #52 | software | `sw/src/config.h` defined `AHB_SPI_S_BASE` for an unmapped window. | Removed. |
| #47 | PnR | `signoff_eco.sh` copied antenna and route-DRC metrics forward instead of re-measuring them. | `fb66c0c`: it resumes at `OpenROAD.CheckAntennas-1`, strips the routing obstructions, and takes route DRC from the last ECO. |
| #46 | PnR | `ROUTING_OBSTRUCTIONS` missed the VSS Metal2 strap at x 651.56–656.60 µm. | Added to `config_ace_hz.yaml`. |
| #51 | PnR | `LIB` paths hard-coded `/foss/pdks`. | `pdk_dir::` in `config_ace_hz.yaml`. |

## Open

| Issue | Area | Summary | Needed |
| --- | --- | --- | --- |
| #49 | sign-off | Max slew and max cap are counted against LibreLane's 3 ns and 0.2 pF defaults: 25 slew and 160 cap violations at max_ss on the taped-out layout. Timing is met. | Agree the limits to sign off against, and record the waiver. |
| — | submission | `info.yaml` still has `drc_ready: false`. | Set it once the waiver is agreed. |

The pin template was confirmed against the organisers' padframe flow: their `project-def-A12/ACE` DEF is identical to
`A12_ACE_hz_placeholder.def` (`reports/tapeout_readiness_15_12_2026.md`, B2).

## Verification owed

- **GLS on the taped-out netlist.** The zero-delay boot tests pass with flops powered up at 0 and at 1 (4/4 each).
  The run with random power-up was not run.
- **GLS on the `dev` netlist.** The zero-delay boot tests with random power-up (job 10451) were running when `dev`
  was updated; the 0 and 1 power-up runs were not done, by decision.
- **[`GRPR-SPIM-011`](../blocks/spi_m/spec.md#GRPR-SPIM-011).** The spec asked for a configurable shift width; the RTL fixes it at 8 bits. Retired pending
  confirmation from the block owner.
- **[`GRPR-QSPI-023`](../blocks/qspi/spec.md#GRPR-QSPI-023).** A reduced start-up SCK was asked for; `CLKDIV` resets to 5 MHz. Retired pending confirmation.
- **Block-bench FST.** The cluster image has no `lz4.h`, so testbenches that trace FST fail to build there. Run them
  with VCD.

## Not applicable to Hazard3

Issues #37 and #39–#41 concern picorv32 and its debug unit, neither of which is in this build. See the
[archive](../archive/index.md).
