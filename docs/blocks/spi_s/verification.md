---
title: "SPI slave verification plan"
---

**DUT:** `hw/rtl/spi_s/ahb_spi_s_regs.sv`, and its connection to the pads and the CPU in the SoC.

**Methods:** an unbounded proof for any bus traffic and any wiggling of the pads (`hw/formal/spi_s/`), a directed and
random cocotb suite with a host model (`hw/tb/spi_s/test_spi_s_regs.py`, 18 tests), and firmware in which the chip's SPI
master talks to its own slave. Six seeded RTL bugs are each caught by the proof, and five more by the wire model of [`V-SPIS-CHK-106`](#V-SPIS-CHK-106) (LSB first, wrong `MISO` bit, no address step, wrong `INBOX` lane, sampling on the falling edge), and three more since (a reply consumed by a read that was not told of it, a write landing at an aliased offset, an aliased offset not erroring).

## Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-SPIS-CHK-101}`V-SPIS-CHK-101` | Formal | AHB-Lite rules, errors exactly where documented, no other wait states | [`GRPR-SPIS-102`](spec.md#GRPR-SPIS-102) | `ahb_spi_s_regs.sby` `soc`, `generic` (`BUS_ERROR`, `ZERO_WAIT`) | ✅ done (unbounded) |
| []{#V-SPIS-CHK-102}`V-SPIS-CHK-102` | Formal | `irq` equals the enabled events, against enables modelled from the bus; off at reset | [`GRPR-SPIS-112`](spec.md#GRPR-SPIS-112) | `ahb_spi_s_regs.sby` (`IRQ_OFF`, `IRQ_IS_EVENT`, `INV_EN`) | ✅ done (unbounded) |
| []{#V-SPIS-CHK-103}`V-SPIS-CHK-103` | Formal | Events fall only on a CPU clear and never lose to one; `ATTN` = `REPLY_READY` | [`GRPR-SPIS-109`](spec.md#GRPR-SPIS-109), [`GRPR-SPIS-111`](spec.md#GRPR-SPIS-111) | `ahb_spi_s_regs.sby` | ✅ done (unbounded) |
| []{#V-SPIS-CHK-104}`V-SPIS-CHK-104` | Formal | Idle after `SS` high, `MISO` released, nothing starts before `SS` has been high, only the CPU writes `OUTBOX` and only the host writes `INBOX` | [`GRPR-SPIS-105`](spec.md#GRPR-SPIS-105), [`GRPR-SPIS-106`](spec.md#GRPR-SPIS-106), [`GRPR-SPIS-107`](spec.md#GRPR-SPIS-107) | `ahb_spi_s_regs.sby` (`SS_IDLE`, `MISO_OE`, `WAIT_SS`, `DISABLED`) | ✅ done (unbounded) |
| []{#V-SPIS-CHK-105}`V-SPIS-CHK-105` | Analysis | No path from `HWDATA` to `HREADYOUT` or `HRESP` | [`GRPR-SPIS-103`](spec.md#GRPR-SPIS-103) | `hw/formal/hready_cone.sh` | ✅ done |
| []{#V-SPIS-CHK-106}`V-SPIS-CHK-106` | Formal | A host's-eye model of the pins, built from the pins and the bus alone, including when the block is selected, what `OUTBOX` holds and `REPLY_READY`: bit order, edges, command and address step match; every `INBOX` byte written holds what was on `MOSI`; an `OUTBOX` read puts the box on `MISO` most significant bit first; `STATUS` bit 0 on `MISO` is the model's `REPLY_READY`, and `REPLY_READY` clears only through a read that was told of it. The claim and `REPLY_READY` model restates the rule, so it checks consistency; the independent check of the rule is `STATUS_RR` (the bit the host is sent is the model's `REPLY_READY`) together with [`V-SPIS-DIR-108`](#V-SPIS-DIR-108). That a consumed reply is whole also rests on firmware leaving `OUTBOX` alone while `REPLY_READY` is 1 ([`GRPR-SPIS-113`](spec.md#GRPR-SPIS-113)) | [`GRPR-SPIS-104`](spec.md#GRPR-SPIS-104), [`GRPR-SPIS-113`](spec.md#GRPR-SPIS-113) | `ahb_spi_s_regs.sby` `soc`, `generic` (`W_CNT`, `W_CMD`, `W_SHIFT`, `W_ADDR`, `OUTBOX_DATA`, the `INBOX` data check) | ✅ done (unbounded) |
| []{#V-SPIS-COV-101}`V-SPIS-COV-101` | Formal | Every event, the interrupt, a whole `OUTBOX` byte on `MISO` and a reply kept through a host read, each reached through a real transaction | [`GRPR-SPIS-108`](spec.md#GRPR-SPIS-108)–[`GRPR-SPIS-112`](spec.md#GRPR-SPIS-112) | `ahb_spi_s_regs.sby` `cover` (all seven reached, including `COV_REPLY_KEPT`: a reply posted during a host read survives it) | ✅ done |
| []{#V-SPIS-DIR-101}`V-SPIS-DIR-101` | Sim | Reset values and bus errors | [`GRPR-SPIS-101`](spec.md#GRPR-SPIS-101), [`GRPR-SPIS-102`](spec.md#GRPR-SPIS-102) | `test_reset_state`, `test_bus_errors` (including six offsets from `0x20` to `0xFFC`) | ✅ done |
| []{#V-SPIS-DIR-102}`V-SPIS-DIR-102` | Sim | Every host address, read and written | [`GRPR-SPIS-104`](spec.md#GRPR-SPIS-104) | `test_host_address_map` | ✅ done |
| []{#V-SPIS-DIR-103}`V-SPIS-DIR-103` | Sim | Messages each way, replies built from bytes, doorbell, overwrite | [`GRPR-SPIS-108`](spec.md#GRPR-SPIS-108), [`GRPR-SPIS-109`](spec.md#GRPR-SPIS-109), [`GRPR-SPIS-110`](spec.md#GRPR-SPIS-110) | `test_host_to_cpu`, `test_cpu_to_host`, `test_reply_ready_follows_byte_0`, `test_doorbell`, `test_overwritten` | ✅ done |
| []{#V-SPIS-DIR-104}`V-SPIS-DIR-104` | Sim | `SS` raised after every bit count | [`GRPR-SPIS-106`](spec.md#GRPR-SPIS-106) | `test_abort_at_every_bit`, `test_partial_reply_read_keeps_ready` | ✅ done |
| []{#V-SPIS-DIR-105}`V-SPIS-DIR-105` | Sim | Pads in GPIO mode, disabled, and disabled mid-transfer | [`GRPR-SPIS-107`](spec.md#GRPR-SPIS-107) | `test_idle_until_ss_high`, `test_disabled` | ✅ done |
| []{#V-SPIS-DIR-106}`V-SPIS-DIR-106` | Sim | Each enable, and a clear at every offset around an event | [`GRPR-SPIS-111`](spec.md#GRPR-SPIS-111), [`GRPR-SPIS-112`](spec.md#GRPR-SPIS-112) | `test_irq_enables`, `test_event_beats_clear` | ✅ done |
| []{#V-SPIS-DIR-107}`V-SPIS-DIR-107` | Sim | Random power-up contents in both boxes; whole words arrive exactly each way, then a short message changes only its own bytes | [`GRPR-SPIS-113`](spec.md#GRPR-SPIS-113) | `test_mailbox_word_contract` | ✅ done |
| []{#V-SPIS-DIR-108}`V-SPIS-DIR-108` | Sim | A CPU write of `OUTBOX` at every `HCLK` offset across a host's read of it: the host either is told of the new reply and gets it whole, or is not and the reply stays ready | [`GRPR-SPIS-109`](spec.md#GRPR-SPIS-109) | `test_reply_posted_during_host_read` | ✅ done |
| []{#V-SPIS-DIR-109}`V-SPIS-DIR-109` | Sim | The host timing minima with every combination of a synchroniser a cycle late on `SS`, `SCK` and `MOSI`, back-to-back transactions; one cycle less lead samples an undriven `MISO`. Every host sample in the suite checks `MISO` is driven | [`GRPR-SPIS-104`](spec.md#GRPR-SPIS-104), [`GRPR-SPIS-105`](spec.md#GRPR-SPIS-105) | `test_host_timing_limits`; random lead, lag, idle and skew in `test_random_traffic` | ✅ done |
| []{#V-SPIS-STM-101}`V-SPIS-STM-101` | Sim | Random messages both ways at random `SCK` speeds, leads, lags, idle times and synchroniser skews | [`GRPR-SPIS-104`](spec.md#GRPR-SPIS-104) | `test_random_traffic` | ✅ done |
| []{#V-SPIS-STM-102}`V-SPIS-STM-102` | Sim | Firmware: the SPI master drives the slave through the real pads, served by interrupts. `SCK` is `HCLK`/32 here; the `HCLK`/10 limit is exercised only in the block testbench | [`GRPR-SPIS-104`](spec.md#GRPR-SPIS-104), [`GRPR-SPIS-108`](spec.md#GRPR-SPIS-108), [`GRPR-SPIS-109`](spec.md#GRPR-SPIS-109) | `sw_spi_s_loop` | ✅ done |
| []{#V-SPIS-STM-103}`V-SPIS-STM-103` | Sim | Clocks from `SS` rising at pad 0 to pad 3 released, through the real synchronisers and pad mux, at every transaction; fails above 3 (measured 2; a limit of 1 fails the test) | [`GRPR-SPIS-114`](spec.md#GRPR-SPIS-114) | `sw_spi_s_loop` (`loop_spi` in `hw/tb/top/test_soc.py`) | ✅ done |

## Regression commands

```bash
fusesoc run --no-export sharc:comms_ip:ahb_spi_s_regs_directed
FW_TEST=spi_s_loop fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
cd hw/formal/spi_s && sby -f ahb_spi_s_regs.sby
```
