---
title: "SPI slave specification"
---

Block requirements for `hw/rtl/spi_s/ahb_spi_s_regs.sv`. See [how it works](index.md) for the register map and the host
protocol.

## Bus interface

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIS-101}`GRPR-SPIS-101` | The block shall be an AHB-Lite subordinate at `0x8000_7000` with the registers of [the register table](index.md#registers), all resetting to 0 except the `INBOX` and `OUTBOX` storage ([`GRPR-SPIS-113`](#GRPR-SPIS-113)). | [`V-SPIS-DIR-101`](verification.md#V-SPIS-DIR-101) |
| []{#GRPR-SPIS-102}`GRPR-SPIS-102` | A write to `INBOX` and any access to a reserved offset shall receive the two-cycle ERROR response and change nothing. Every other access shall complete with no wait state. | [`V-SPIS-CHK-101`](verification.md#V-SPIS-CHK-101), [`V-SPIS-DIR-101`](verification.md#V-SPIS-DIR-101) |
| []{#GRPR-SPIS-103}`GRPR-SPIS-103` | `HREADYOUT` and `HRESP` shall be functions of flip-flops only. | [`V-SPIS-CHK-105`](verification.md#V-SPIS-CHK-105) |

## Host side

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIS-104}`GRPR-SPIS-104` | The host side shall be SPI mode 0, most significant bit first, for `SCK` up to `HCLK`/10, with the command byte and address map of [the host protocol](index.md#for-whoever-connects-a-host). Unmapped reads return 0 and unmapped writes are ignored. | [`V-SPIS-CHK-106`](verification.md#V-SPIS-CHK-106), [`V-SPIS-DIR-102`](verification.md#V-SPIS-DIR-102), [`V-SPIS-STM-101`](verification.md#V-SPIS-STM-101), [`V-SPIS-STM-102`](verification.md#V-SPIS-STM-102) |
| []{#GRPR-SPIS-105}`GRPR-SPIS-105` | `MISO` shall be driven only while the block is enabled and `SS` is low. | [`V-SPIS-CHK-104`](verification.md#V-SPIS-CHK-104) |
| []{#GRPR-SPIS-106}`GRPR-SPIS-106` | `SS` high shall return the host side to idle from any state. A byte cut short is dropped; whole bytes before it count. | [`V-SPIS-CHK-104`](verification.md#V-SPIS-CHK-104), [`V-SPIS-DIR-104`](verification.md#V-SPIS-DIR-104) |
| []{#GRPR-SPIS-107}`GRPR-SPIS-107` | After `ENABLE` is set, the block shall ignore the host until it has seen `SS` high. Clearing `ENABLE` stops a transaction at once. | [`V-SPIS-CHK-104`](verification.md#V-SPIS-CHK-104), [`V-SPIS-DIR-105`](verification.md#V-SPIS-DIR-105) |
| []{#GRPR-SPIS-114}`GRPR-SPIS-114` | With the pad synchronisers on, `MISO` shall be released within 3 `HCLK` cycles (300 ns at 10 MHz), plus pad delay, of `SS` rising at the pad. A host that shares `MISO` with another device shall leave at least that long between raising `SS` and the other device driving `MISO`. | [`V-SPIS-STM-103`](verification.md#V-SPIS-STM-103) |

## Events

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIS-108}`GRPR-SPIS-108` | `HOST_WROTE` shall set when `SS` rises after at least one whole `INBOX` byte. If `HOST_WROTE` was still set, the data shall land and `OVERWRITTEN` shall set. | [`V-SPIS-COV-101`](verification.md#V-SPIS-COV-101), [`V-SPIS-DIR-103`](verification.md#V-SPIS-DIR-103), [`V-SPIS-STM-102`](verification.md#V-SPIS-STM-102) |
| []{#GRPR-SPIS-109}`GRPR-SPIS-109` | A CPU write covering `OUTBOX` byte 0 shall set `REPLY_READY`. When `SS` rises after at least one whole `OUTBOX` byte was read, `REPLY_READY` shall clear and `HOST_READ` shall set. `ATTN` shall equal `REPLY_READY`. | [`V-SPIS-CHK-103`](verification.md#V-SPIS-CHK-103), [`V-SPIS-DIR-103`](verification.md#V-SPIS-DIR-103), [`V-SPIS-STM-102`](verification.md#V-SPIS-STM-102) |
| []{#GRPR-SPIS-110}`GRPR-SPIS-110` | `DOORBELL` shall set when the host writes 1 to bit 0 of address `0x1`. | [`V-SPIS-DIR-103`](verification.md#V-SPIS-DIR-103) |
| []{#GRPR-SPIS-111}`GRPR-SPIS-111` | An event shall clear only when the CPU writes 1 to it. An event in the same cycle as its clear shall win. | [`V-SPIS-CHK-103`](verification.md#V-SPIS-CHK-103), [`V-SPIS-DIR-106`](verification.md#V-SPIS-DIR-106) |
| []{#GRPR-SPIS-112}`GRPR-SPIS-112` | `irq` shall be high exactly while an event is set whose `IRQ_EN` bit is set, so it cannot rise after reset until software enables an event. | [`V-SPIS-CHK-102`](verification.md#V-SPIS-CHK-102), [`V-SPIS-COV-101`](verification.md#V-SPIS-COV-101), [`V-SPIS-DIR-106`](verification.md#V-SPIS-DIR-106) |

## Mailboxes

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIS-113}`GRPR-SPIS-113` | `INBOX` and `OUTBOX` shall have no reset. A message is the whole 32-bit word: a byte not written since reset is undefined, and a byte not written in the latest message keeps its value from the one before. Each box is read only once its flag says it holds a message, `HOST_WROTE` for `INBOX` and `REPLY_READY` (or `ATTN`) for `OUTBOX`. | [`V-SPIS-CHK-106`](verification.md#V-SPIS-CHK-106), [`V-SPIS-DIR-107`](verification.md#V-SPIS-DIR-107) |
