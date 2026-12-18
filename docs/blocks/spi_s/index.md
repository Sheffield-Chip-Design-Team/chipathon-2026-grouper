---
title: "SPI slave"
---

`ahb_spi_s_regs` (`hw/rtl/spi_s/ahb_spi_s_regs.sv`) lets an outside SPI host exchange short messages with the firmware:
four shared bytes each way, a doorbell, and four events that can each interrupt the CPU. It is off at reset.
[Specification](spec.md) · [Verification plan](verification.md)

The FIFO-based `ahb_spi_s.sv` in the same directory is the picorv32-era block. It is not in the SoC.

## Structure

```{mermaid}
flowchart LR
  HOST([SPI host]) -- "pads 0-2: SS, SCK, MOSI" --> SYNC[grouper_soc_top<br/>2-flop synchronisers]
  SYNC --> W[wire side<br/>command, address, shift register]
  W -- "bytes written" --> IN[INBOX<br/>4 bytes]
  OUT[OUTBOX<br/>4 bytes] --> W
  W -- "pad 3: MISO" --> HOST
  W --> EV[events<br/>HOST_WROTE HOST_READ<br/>DOORBELL OVERWRITTEN]
  IN --> R[AHB registers 0x8000_7000]
  R --> OUT
  EV --> R
  R -- "irq 2" --> CPU([Hazard3])
  R -- "pad 15: ATTN = REPLY_READY" --> HOST
```

The wire is sampled with the system clock, so there is no second clock domain. That limits `SCK` to a tenth of the
system clock: 1 MHz at 10 MHz.

## For whoever connects a host

- SPI mode 0 (`SCK` idles low, data sampled on the rising edge), most significant bit first, 3.3 V.
- Pull `SS` low for a transaction and high after it. `MISO` is driven only while `SS` is low.
- Byte 1 is the command: bit 7 = 1 to write, 0 to read; bits 6:4 = 0; bits 3:0 = address. The status byte comes back
  during it, so one byte is enough to poll.
- Data bytes follow. The address steps after each one and stops at `0xF`.

| Address | Access | Contents |
| --- | --- | --- |
| `0x0` | read | `STATUS`: bit 0 `REPLY_READY`, 1 `INBOX_FULL`, 2 `DOORBELL` not yet seen, 3 `OVERWRITTEN`, 7:4 always `0xA` |
| `0x1` | write | `DOORBELL`: bit 0 = 1 rings it |
| `0x4`–`0x7` | write | `INBOX`, bytes 0–3 |
| `0x8`–`0xB` | read | `OUTBOX`, bytes 0–3 |

Any other read returns 0 and any other write is ignored.

| To do this | Send | Get back |
| --- | --- | --- |
| check the chip is there | `00` | `Ax` (`00` or `FF`: not enabled) |
| send `11 22 33 44` | `84 11 22 33 44`, once `INBOX_FULL` is 0 | status, then don't care |
| read the reply | `08 00 00 00 00`, once `ATTN` or `REPLY_READY` is 1 | status, then 4 bytes |
| ring the doorbell | `81 01` | status, then don't care |

Read the whole reply in one transaction: `REPLY_READY` and `ATTN` clear when `SS` rises after at least one whole byte of
it. A read consumes only a reply its own `STATUS` byte announced. If that byte's `REPLY_READY` is 0, throw the data away:
a reply the firmware posts during the read stays ready, and `ATTN` stays high, for the next one
([`GRPR-SPIS-109`](spec.md#GRPR-SPIS-109)). So polling with `08 00 00 00 00` and checking the status afterwards is safe. A message sent in several transactions should end with the doorbell, with the firmware ignoring `HOST_WROTE`.

Timing at the pads, in `HCLK` cycles, allowing for the synchronisers
([`GRPR-SPIS-104`](spec.md#GRPR-SPIS-104)):

|  | Minimum | At 10 MHz |
| --- | --- | --- |
| `SCK` high, `SCK` low | 5 | 500 ns (`SCK` ≤ 1 MHz) |
| `SS` falling to the first `SCK` rise | 4 | 400 ns |
| last `SCK` rise to `SS` rising | 2 (mode 0 already gives half an `SCK` period) | 200 ns |
| `SS` high between transactions | 2 | 200 ns |

Add the pad and board delays to each. The 5-cycle `SCK` phase is tight: with every synchroniser resolving late,
`MISO` changes one `HCLK` (100 ns at 10 MHz) before the host's sampling edge, and that cycle also has to cover the pad
input and output delays, the board and the host's setup time. At a slower `HCLK` the margin grows with the period. After raising `SS`, the slave keeps driving `MISO` for up to 3 `HCLK` cycles (300 ns at 10 MHz), the time `SS` takes
through the pad synchroniser. On a shared `MISO` line, leave at least that long before selecting the next device
([`GRPR-SPIS-114`](spec.md#GRPR-SPIS-114)).

Keep the input synchronisers on pads 0-2 (`GPIO_SYNC_EN_N` bits 0-2 clear) while the slave is enabled. Bypassed,
`SS`, `SCK` and `MOSI` reach several flops unsynchronised, which can drop or double a bit.

A message is the whole 32-bit word, each way. The boxes have no reset, so a byte nobody has written since power-on
holds anything, and a byte left out of a message keeps the previous message's value
([`GRPR-SPIS-113`](spec.md#GRPR-SPIS-113)). Send and reply with all four bytes unless both ends agree which bytes count.

## Registers

Base `0x8000_7000`, 32-bit. Everything resets to 0 except the `INBOX` and `OUTBOX` storage, which has no reset.

| Offset | Name | Access | Function |
| --- | --- | --- | --- |
| `0x00` | `CTRL` | RW | bit 0 `ENABLE` |
| `0x04` | `STATUS` | W1C / RO | events, write 1 to clear: 0 `HOST_WROTE`, 1 `HOST_READ`, 2 `DOORBELL`, 3 `OVERWRITTEN`. Read-only: 4 `REPLY_READY`, 5 `BUSY` |
| `0x08` | `IRQ_EN` | RW | bits 3:0, one enable per event |
| `0x0C` | `INBOX` | RO | the host's word; byte 0 in bits 7:0 (write: ERROR). Not reset: valid once `HOST_WROTE` is set |
| `0x10` | `OUTBOX` | WO | the reply; byte writes allowed, reads 0. Not reset: write the whole word |
| `0x14`–`0xFFC` | — | — | reserved: ERROR (nothing aliases) |

## Using it from firmware

`sw/src/drivers/spi_s/spi_s.h`. The pads come first: `GPIO_ALTSEL` on 0–3 and 15, `GPIO_IE` on 0–2. While a pad is in
GPIO mode it reads 0, which looks like a selected slave, so the block stays idle until it has been enabled **and** has
seen `SS` high. For the same reason, clear `CTRL.ENABLE` before taking pads 0–2 back to GPIO: switched while enabled,
`SS` would read 0 and hold the block in a transaction.

```c
void spi_s_irq_handler(void) {
  uint32_t word;
  if (spi_s_receive(&word)) spi_s_reply(word + 1);
}
...
spi_s_init(SPI_S_HOST_WROTE);              // the block's own enable
set_irq_mask(0xfffffff8 & ~IRQ_SPI_S);     // and the core's
```

Read `INBOX` before clearing `HOST_WROTE`: clearing it tells the host it may write again. Leave `OUTBOX` alone while
`REPLY_READY` is 1. Write the reply as one word, or byte 0 last, because writing byte 0 is what makes it ready.
