---
title: "SPI master specification"
---

**Owner:** Safaa
**Status:** RTL design 
**Related:** [how it works](index.md) · [SoC specification](../../system/spec.md) · [verification plan](verification.md) · bug tracker `hw/rtl/spi_m/spi_m_bugs.md`

---

## Purpose

SPI master peripheral that lets the CPU issue SPI transactions to an external SPI/QPI memory device (APS6404L-compatible command set), via an AHB-Lite slave interface. Fits the boot-sequence note that SPI (and QSPI) may be used for extended external storage once the initial UART-loaded program is running (see [SoC specification § Boot](../../system/spec.md#boot)).

## Protocols / Standards Conformity

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIM-001}`GRPR-SPIM-001` | There shall be an AHB-Lite subordinate interface on the CPU side. | [`V-SPIM-CHK-001`](verification.md#V-SPIM-CHK-001), [`V-SPIM-CHK-017`](verification.md#V-SPIM-CHK-017), [`V-SPIM-STM-001`](verification.md#V-SPIM-STM-001) |
| []{#GRPR-SPIM-002}`GRPR-SPIM-002` | SPI mode 0 (and mode 3, see [`GRPR-SPIM-006`](#GRPR-SPIM-006)) shall be supported. | [`V-SPIM-COV-001`](verification.md#V-SPIM-COV-001), [`V-SPIM-STM-002`](verification.md#V-SPIM-STM-002) |
| []{#GRPR-SPIM-003}`GRPR-SPIM-003` | Serial data shall be transmitted MSB-first, on the MOSI port. | [`V-SPIM-COV-001`](verification.md#V-SPIM-COV-001) |
| []{#GRPR-SPIM-004}`GRPR-SPIM-004` | Command/transaction set shall be compatible with the [APS6404L](https://www.pjrc.com/store/APS6404L_3SQR.pdf) datasheet's SPI-mode command encoding. | [`V-SPIM-CHK-002`](verification.md#V-SPIM-CHK-002), [`V-SPIM-STM-003`](verification.md#V-SPIM-STM-003) |
| []{#GRPR-SPIM-INFO-001}`GRPR-SPIM-INFO-001` | Transaction timing/behavior shall be validated for compatibility with the Raspberry Pi Pico (RP2040) hardware SPI peripheral | [`V-SPIM-CHK-003`](verification.md#V-SPIM-CHK-003) |

## Key Functionality

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIM-005}`GRPR-SPIM-005` | The block shall receive read/write commands from the CPU over AHB-Lite and translate them into SPI transactions per the APS6404L command set. | [`V-SPIM-CHK-002`](verification.md#V-SPIM-CHK-002), [`V-SPIM-STM-004`](verification.md#V-SPIM-STM-004) |
| []{#GRPR-SPIM-006}`GRPR-SPIM-006` | The block shall support `SPI_READ`, `FAST_READ`, `SPI_WRITE`, and `FAST_WRITE` commands. | [`V-SPIM-STM-003`](verification.md#V-SPIM-STM-003) |
| []{#GRPR-SPIM-007}`GRPR-SPIM-007` | The block shall drive the target external SPI device and support both read and write transactions. | [`V-SPIM-CHK-002`](verification.md#V-SPIM-CHK-002), [`V-SPIM-CHK-004`](verification.md#V-SPIM-CHK-004) |
| []{#GRPR-SPIM-008}`GRPR-SPIM-008` | The block shall expose a transaction complete  flag to the CPU. | [`V-SPIM-CHK-001`](verification.md#V-SPIM-CHK-001), [`V-SPIM-STM-005`](verification.md#V-SPIM-STM-005) |
| []{#GRPR-SPIM-009}`GRPR-SPIM-009` | `CPOL` and `CPHA` shall be independently programmable (SPI mode 0 or mode 3). | [`V-SPIM-CHK-005`](verification.md#V-SPIM-CHK-005), [`V-SPIM-STM-002`](verification.md#V-SPIM-STM-002) |

### SPI Transactions
| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIM-018}`GRPR-SPIM-018` | A SPI phase shall end only after the final bit's sampling edge. | [`V-SPIM-CHK-009`](verification.md#V-SPIM-CHK-009) |
| []{#GRPR-SPIM-019}`GRPR-SPIM-019` | Each SPI byte transfer shall occupy exactly 8 SCK cycles. | [`V-SPIM-CHK-009`](verification.md#V-SPIM-CHK-009) |
| []{#GRPR-SPIM-020}`GRPR-SPIM-020` | CS_N shall be de-asserted after every transaction. | [`V-SPIM-CHK-006`](verification.md#V-SPIM-CHK-006) |
| []{#GRPR-SPIM-021}`GRPR-SPIM-021` | A reset asserted mid-transaction shall drop that transaction: CS_N shall be de-asserted, both FIFOs emptied and all registers returned to their reset values. The dropped transaction shall not be resumed or replayed. | [`V-SPIM-CHK-014`](verification.md#V-SPIM-CHK-014) |
| []{#GRPR-SPIM-022}`GRPR-SPIM-022` | Clearing `CTRL.ENABLE` shall not terminate a transaction already in progress. A `CTRL` write while `STATUS.BUSY` is 1 is ignored and sets `IRQ_STATUS.CFG_ERR`, so the in-flight transaction always runs to completion. | [`V-SPIM-CHK-015`](verification.md#V-SPIM-CHK-015), [`V-SPIM-CHK-018`](verification.md#V-SPIM-CHK-018) |
| []{#GRPR-SPIM-024}`GRPR-SPIM-024` | A `DATA` write shall queue one byte per asserted byte lane of `HSIZE`, low lane first, one lane per cycle of its own data phase. `HREADYOUT` stays low while lanes remain and the TX FIFO has room, so a word store into a FIFO with room for four bytes takes 3 wait states. The first cycle that finds the FIFO full ends the transfer: the remaining lanes are dropped and `IRQ_STATUS.OVERFLOW` is set. The stall is never paced by the SPI wire | [`V-SPIM-CHK-010`](verification.md#V-SPIM-CHK-010), [`V-SPIM-CHK-011`](verification.md#V-SPIM-CHK-011), [`V-SPIM-CHK-012`](verification.md#V-SPIM-CHK-012), [`V-SPIM-CHK-013`](verification.md#V-SPIM-CHK-013), [`V-SPIM-COV-005`](verification.md#V-SPIM-COV-005), [`V-SPIM-STM-010`](verification.md#V-SPIM-STM-010) |
| []{#GRPR-SPIM-025}`GRPR-SPIM-025` | Every lane of a `DATA` write shall be pushed or dropped before that transfer's data phase completes. Nothing of the store shall remain pending afterwards, so a following IDLE or transfer, or a CPU reset ([`GRPR-SOC-032`](../../system/spec.md#GRPR-SOC-032)), cannot stall it or lose its data. (Issue #45.) | [`V-SPIM-CHK-012`](verification.md#V-SPIM-CHK-012), [`V-SPIM-CHK-016`](verification.md#V-SPIM-CHK-016), [`V-SPIM-CHK-017`](verification.md#V-SPIM-CHK-017) |
| []{#GRPR-SPIM-026}`GRPR-SPIM-026` | Byte and halfword writes to `CTRL` and `CMD` shall change only the fields in the byte lanes they select; a field that straddles a lane boundary takes each bit from its own lane. `CMD.START` shall act only with lane 0 and the flush bits only with lane 3. A `CTRL` or `CMD` write while `STATUS.BUSY` is 1 is refused with `CFG_ERR`, whatever lanes it covers. (SPIM-ISSUE-033.) | [`V-SPIM-CHK-018`](verification.md#V-SPIM-CHK-018) |


## Block Diagram

TODO

## uArch Diagram

TODO

## Parameters and Configurations

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIM-010}`GRPR-SPIM-010` | SCK shall be generated from the system clock by a programmable divider: SCK = f<sub>clk</sub> / (2 × (`CTRL.CLKDIV` + 1)). | [`V-SPIM-CHK-007`](verification.md#V-SPIM-CHK-007) |
| []{#GRPR-SPIM-011}`GRPR-SPIM-011` | Configurable shift-register width. *Retired: the design fixed the width at 8 bits ([`GRPR-SPIM-019`](#GRPR-SPIM-019)); to be confirmed with the block owner.* | Retired |
| []{#GRPR-SPIM-012}`GRPR-SPIM-012` | Clock divider ratio, `CPOL`, and `CPHA` shall all be programmable over the AHB bus. | [`V-SPIM-STM-001`](verification.md#V-SPIM-STM-001) |
| []{#GRPR-SPIM-016}`GRPR-SPIM-016` | Only SPI Mode 0 and 3 shall be supported - attempts to configure the CPOL and CPHA fields to different values shall give a 2-cycle AHBlite Error Response. The check is registered: a `CTRL` write that covers lane 0 takes one wait state, then completes with OKAY or the ERROR, so `HWDATA` has no combinational path to `HREADYOUT`/`HRESP`. A `CTRL` write that does not cover lane 0 takes none | [`V-SPIM-CHK-005`](verification.md#V-SPIM-CHK-005), [`V-SPIM-CHK-013`](verification.md#V-SPIM-CHK-013), [`V-SPIM-CHK-019`](verification.md#V-SPIM-CHK-019) |
| []{#GRPR-SPIM-023}`GRPR-SPIM-023` | `FIFO_DEPTH` shall be parameterisable up to 8 entries. | [`V-SPIM-COV-002`](verification.md#V-SPIM-COV-002), [`V-SPIM-STM-008`](verification.md#V-SPIM-STM-008) |

## IOs and External Interfaces

| Port | Direction | Width | Description |
| --- | --- | --- | --- |
| `HADDR`/`HBURST`/`HMASTLOCK`/`HPROT`/`HSIZE`/`HTRANS`/`HWDATA`/`HWRITE` | in | — | AHB-Lite master-driven signals |
| `HRDATA`/`HREADYOUT`/`HRESP` | out | — | AHB-Lite subordinate response |
| `HREADYIN`/`HSEL` | in | — | AHB-Lite decoder signals |
| `spi_m_mosi_o` | out | — | Master OUT, Slave IN |
| `spi_m_miso_i` | in | — | Master IN, Slave OUT |
| `spi_m_sck_o` | out | — | Master OUT, Slave IN |
| `spi_m_cs_n_o` | out | — | Chip Select Output |
| `irq` | out | — | Combined interrupt output |

 External pin multiplexing depends on the  [GPIO mux](../gpio/index.md) pin-sharing scheme.

## Register Map

| Offset | Name | Access | Reset | Purpose |
| --- | --- | --- | --- | --- |
| 0x00 | CTRL | R/W | 0x0000_0100 | Static config: mode, clock, enable |
| 0x04 | CMD | R/W | 0x0000_0000 | Per-transfer descriptor + START |
| 0x08 | STATUS | RO | 0x0000_000A | Live state and FIFO flags |
| 0x0C | IRQ_STATUS | W1C | 0x0000_0000 | Latched done/error events |
| 0x10 | IRQ_EN | R/W | 0x0000_0000 | Per-source interrupt enables |
| 0x14 | ADDR | R/W | 0x0000_0000 | Address phase payload |
| 0x18 | DATA | R/W | — | TX FIFO push (write) / RX FIFO pop (read) |

Unlisted bits are reserved: write 0, read 0.

## CTRL — 0x00

Written once at init. Not touched per transfer.

| Bits | Field | Access | Description |
| --- | --- | --- | --- |
| 0 | CPHA | R/W | Clock phase |
| 1 | CPOL | R/W | Clock polarity |
| 3 | ENABLE | R/W | SPI Master Enable. The block only runs while this is 1; a `CMD.START` written while it is 0 is ignored and sets `IRQ_STATUS.CFG_ERR` |
| 15:8 | CLKDIV | R/W | SCLK = fclk / (2 × (CLKDIV + 1)) |
| 16 | IE_COMPLETE | R/W | Interrupt enable for `IRQ_STATUS.TXN_COMPLETE` |
| 17 | IE_ERR | R/W | Interrupt enable for the `IRQ_STATUS` error bits |

Reset value `0x0000_0100`: CLKDIV = 1, giving the 2.5 MHz default SCK of [`GRPR-SPIM-013`](#GRPR-SPIM-013)
from a 10 MHz system clock. The block is disabled at reset,
so firmware must set ENABLE before the first transfer.

Writing CTRL while STATUS.BUSY = 1 is ignored and sets `IRQ_STATUS.CFG_ERR`.
CPOL and CPHA must be written equal — only modes 0 and 3 are supported, and an
unequal pair is rejected with a two-cycle AHB ERROR response ([`GRPR-SPIM-016`](#GRPR-SPIM-016)).

The mode check is registered rather than decoded from `HWDATA` in the data phase:
a `CTRL` write covering lane 0 (CPHA, CPOL, ENABLE) holds `HREADYOUT` low for one
cycle while the CPOL/CPHA compare is captured, then completes with OKAY (the write
lands) or the two-cycle ERROR (nothing lands). The combinational version put the
CPU's write data on a path straight back into its own `HREADY`, which was one of
the longest paths at the slow corner. Writes to lanes 1-3 only (CLKDIV, the
interrupt enables) take no wait state.

## CMD — 0x04

Write with START = 1 to launch a transfer. Single-store kickoff.

| Bits | Field | Access | Description |
| --- | --- | --- | --- |
| 0 | START | R/W | Self-clearing. Always reads 0 |
| 8:1 | OPCODE | R/W | Raw 8-bit opcode, sent when CMD_EN = 1 |
| 9 | CMD_EN | R/W | Emit command phase |
| 10 | ADDR_EN | R/W | Emit address phase from ADDR |
| 12:11 | ADDR_BYTES | R/W | 0 = 1 byte, 1 = 2, 2 = 3, 3 = 4 |
| 13 | DATA_EN | R/W | Emit data phase |
| 14 | DIR | R/W | 0 = write (drain TX FIFO), 1 = read (fill RX FIFO) |
| 19:15 | DUMMY | R/W | 0–31 dummy SCLK cycles between address and data |
| 27:20 | DATA_LEN | R/W | Data phase length in bytes, minus 1. Range 1–256 |
| 28 | RX_FLUSH | R/W | Flush the RX FIFO |
| 29 | TX_FLUSH | R/W | Flush the TX FIFO |

Phase order: CMD → ADDR → DUMMY → DATA. Any phase may be omitted.
LEN and DIR are ignored when DATA_EN = 0.

START, RX_FLUSH and TX_FLUSH are single-cycle pulses: they act on the write
and always read back 0. A flush may be requested with START = 0 to reset a
FIFO without launching a transfer.

## STATUS — 0x08 (read-only)

| Bits | Field | Description |
| --- | --- | --- |
| 0 | BUSY | Transfer in progress. Set from the cycle after the `CMD` store that starts it (the START cycle included, SPIM-ISSUE-040), so a poll straight after START reads 1 |
| 1 | TX_EMPTY | TX FIFO empty |
| 2 | TX_FULL | TX FIFO full |
| 3 | RX_EMPTY | RX FIFO empty |
| 4 | RX_FULL | RX FIFO full |
| 15:5 | RSVD | - |

Reset value 0x0A reflects TX_EMPTY = 1 and RX_EMPTY = 1.

## IRQ_STATUS — 0x0C (write-1-to-clear)

| Bits | Field | Description |
| --- | --- | --- |
| 0 | TXN_COMPLETE | Transfer completed |
| 1 | UNDERRUN | A data byte was needed with the TX FIFO empty during a transfer |
| 2 | OVERRUN | An RX byte arrived with the RX FIFO full during a transfer |
| 3 | CFG_ERR | START while BUSY, START while disabled, illegal CPOL/CPHA pair, or a CTRL write while BUSY |
| 4 | UNDERFLOW | AHB read of `DATA` with the RX FIFO empty |
| 5 | OVERFLOW | AHB write to `DATA` with the TX FIFO full |

The wire events and the AHB access errors are on separate bits
(`SPIM-SPEC-001`): `UNDERRUN`/`OVERRUN` are the in-transfer FIFO events, and
`UNDERFLOW`/`OVERFLOW` are the bus-side access errors. All four are
independently enabled and cleared.

Interrupt asserts when (TXN_COMPLETE & CTRL.IE_COMPLETE) or
((UNDERRUN | OVERRUN | UNDERFLOW | OVERFLOW | CFG_ERR) & CTRL.IE_ERR), with
each source additionally gated by its own `IRQ_EN` bit.

## IRQ_EN — 0x10

Per-source enables, at the same bit positions as `IRQ_STATUS`. A source
contributes to `irq` only when its `IRQ_EN` bit **and** the matching
`CTRL.IE_COMPLETE` / `CTRL.IE_ERR` master enable are both set.

| Bits | Field | Access | Description |
| --- | --- | --- | --- |
| 0 | TXN_COMPLETE | R/W | Enable the transfer-complete interrupt |
| 1 | UNDERRUN | R/W | Enable the underrun interrupt |
| 2 | OVERRUN | R/W | Enable the overrun interrupt |
| 3 | CFG_ERR | R/W | Enable the configuration-error interrupt |
| 4 | UNDERFLOW | R/W | Enable the RX-FIFO-empty read interrupt |
| 5 | OVERFLOW | R/W | Enable the TX-FIFO-full write interrupt |

## ADDR — 0x14

| Bits | Field | Access | Description |
| --- | --- | --- | --- |
| 31:0 | ADDR | R/W | Address payload. CMD.ADDR_BYTES selects how many low-order bytes are sent, MSB first within the field |

For a 24-bit device address, set ADDR_BYTES = 2 and place the address in bits 23:0.

## DATA — 0x18

| Access | Behaviour |
| --- | --- |
| Write | Pushes 1–4 bytes into the TX FIFO, one per asserted `HSIZE` byte lane |
| Read | Pops from the RX FIFO |

Reading an empty RX FIFO returns the last popped value and sets
`IRQ_STATUS.UNDERFLOW`. Writing a full TX FIFO is dropped and sets
`IRQ_STATUS.OVERFLOW`. These are the bus-side errors — the in-transfer
`UNDERRUN`/`OVERRUN` bits are set by the wire-side FIFO events instead.

### Multi-byte push and bus stall ([`GRPR-SPIM-024`](#GRPR-SPIM-024))

A `DATA` write queues one byte per asserted byte lane, **low lane first**: a
32-bit store of `0xDDCCBBAA` sends `AA`, `BB`, `CC`, `DD`. That ordering is
what both the address phase and the APS6404L expect, so firmware can hand over
four payload bytes in one store instead of four byte stores.

The TX FIFO accepts one write per cycle, so the lanes are serialised inside the
store's own data phase, one lane per cycle. `HREADYOUT` stays low while lanes
remain and the FIFO has room, so the whole push is a single AHB transfer and
nothing of it is left pending when the transfer completes ([`GRPR-SPIM-025`](#GRPR-SPIM-025),
issue #45). With room in the FIFO the cost is:

| Store size | Lanes | Wait states |
| --- | --- | --- |
| byte | 1 | 0 |
| half | 2 | 1 |
| word | 4 | 3 |

A single-lane store is accepted in the cycle it lands, so the byte-at-a-time
driver loop costs no wait states.

Two properties bound the stall deliberately:

- **It is bounded by lane count, not by the wire.** At most 3 wait states for a
  32-bit store, independent of `CLKDIV` or the state of the transfer.
- **It is never device-paced.** A store that finds the TX FIFO full completes
  immediately rather than waiting for the device to drain it; the remaining
  lanes are dropped and `IRQ_STATUS.OVERFLOW` is set. Stalling on the device
  would deadlock the SoC — `cpu_ss` is single-master, so a held `HREADY` blocks
  instruction fetch and the CPU could never run the loop that empties the FIFO.
  Back-pressure for a `DATA_LEN` longer than `FIFO_DEPTH` is expressed through
  `STATUS`/`IRQ_STATUS` polling instead, as described under Data-phase Flow
  Control below.

## Data-phase Flow Control

If the data phase of a write needs a byte the TX FIFO cannot supply, SCK stops
and `CS_N` stays asserted until firmware pushes another byte through `DATA`;
`IRQ_STATUS.UNDERRUN` is set. The transfer then resumes where it left off, so
a `DATA_LEN` larger than `FIFO_DEPTH` is the normal case rather than an error.
Stalling mid-byte is not possible — the stall is taken at a byte boundary — so
no partial byte is ever emitted.

This wire-side stall is distinct from the bus-side stall of [`GRPR-SPIM-024`](#GRPR-SPIM-024):
this one holds *SCK* for as long as the device needs, and is released by
firmware pushing more data; that one holds *`HREADYOUT`* for at most three
cycles while a multi-lane store drains into the FIFO. The block never holds the
bus waiting for the wire.

## Clocking Strategy

Single clock domain. SCK is generated by dividing the system clock (see [`GRPR-SPIM-010`](#GRPR-SPIM-010) for the unresolved frequency/ratio question).

## Reset Strategy

The block shall have an active-low reset that shall be asynchronously asserted
and synchronously de-asserted.

**A reset asserted mid-transaction drops that transaction** ([`GRPR-SPIM-021`](#GRPR-SPIM-021)).
`CS_N` de-asserts, SCK returns to its idle level, both FIFOs are emptied and
every register returns to its reset value — so any bytes already queued for
that transfer are lost along with it. The block does not resume or replay the
dropped transaction, and firmware gets no completion event for it: whatever
bytes had already been clocked out are simply the last thing the external
device saw, and it is the firmware's responsibility to re-issue the transfer
and to account for a device left mid-command. Nothing partial is retried
automatically.

**Clearing `CTRL.ENABLE` does not abort a transaction in progress**
([`GRPR-SPIM-022`](#GRPR-SPIM-022)). `CTRL` writes are rejected while `STATUS.BUSY` is 1 — the
write is ignored and `IRQ_STATUS.CFG_ERR` is set — so `ENABLE` cannot drop
part-way through a transfer. A transaction that has started always runs to
completion; `ENABLE` only gates whether a *new* one can start. Reset is
therefore the only way to terminate a transfer early.

## CDC Strategy

Fully synchronous design. `MISO` is sampled on the trailing edge of each SCK period, the slave's sampling edge (rising in both mode 0 and mode 3), once per period, and only during a read data phase; it is **not** sampled on the bare bus clock. The source material notes MISO needs a 2-stage synchroniser located inside the GPIO Mux, i.e. this block does not handle that synchronization itself — see [GPIO](../gpio/index.md) (the pad synchronisers).

## Performance Targets

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIM-013}`GRPR-SPIM-013` | Default SCK 2.5 MHz, 5 MHz max, 19.5 kHz min (10 MHz system clk, [`GRPR-SOC-011`](../../system/spec.md#GRPR-SOC-011)) | [`V-SPIM-CHK-007`](verification.md#V-SPIM-CHK-007), [`V-SPIM-CHK-008`](verification.md#V-SPIM-CHK-008) |

## Size Estimate

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-SPIM-015}`GRPR-SPIM-015` | About 1,500–2,000 gate equivalents (GE), per the source deck. | Waived: an estimate, not a pass/fail requirement; `make measure-ge` reports the synthesised size |

## Open Items

- [`GRPR-SPIM-004`](#GRPR-SPIM-004) — Pico/RP2040 SPI compatibility has no concrete pass/fail criteria yet.
- `SPIM-SPEC-001` — **Resolved.** The AHB access errors have been split out
  onto their own bits: `UNDERFLOW` (bit 4) is an AHB read of an empty RX FIFO
  and `OVERFLOW` (bit 5) an AHB write to a full TX FIFO, leaving `UNDERRUN`
  (bit 1) and `OVERRUN` (bit 2) as the in-transfer wire events only. All four
  are independently enabled through `IRQ_EN` and cleared by W1C.
- `SPIM-SPEC-003` — FIFO depth is fixed at 4 entries (`FIFO_DEPTH`), so the
  `STATUS` level fields would need only 3 bits. They are currently not
  implemented at all; `STATUS` exposes the empty/full flags only.
- `SPIM-SPEC-005` — `CS_N` timing is deterministic: `CS_N` falls a half SCK
  period (`CLKDIV`+1 `HCLK`) before the first SCK edge and rises a half period
  plus one `HCLK` after the last one. No numeric requirement is stated; the
  wire-timing tests check these figures.
- `SPIM-SPEC-006` — Standard CPHA: in mode 0 MOSI changes on the falling
  (trailing) edge and both ends sample on the rising edge; in mode 3 MOSI
  changes on the falling (leading) edge and both ends sample on the rising
  (trailing) edge. MOSI has a half SCK period of setup and hold at every
  divider (`SPIM-ISSUE-034`/`-036`, fixed 17 Dec 2026).
- `SPIM-SPEC-010` — **Resolved.** The duplicate requirement IDs are gone: the
  SPI Transactions requirements that reused IDs 014, 016 and 017 are
  now `-018`/`-019`/`-020`, and the `FIFO_DEPTH` requirement that collided with
  the mode requirement on `-017` is now `-023`. [`GRPR-SPIM-016`](#GRPR-SPIM-016) is left to the
  mode restriction alone, which is what the rest of the document references.
- `SPIM-SPEC-011` — **Resolved.** [`GRPR-SPIM-003`](#GRPR-SPIM-003) states the transmit port as
  MOSI. The CDC section's claim that MISO is "sampled on the rising bus clock
  edge" is also corrected — it is sampled on the SCK sampling edge, matching
  `SPIM-SPEC-006` and `hw/rtl/spi_m/spi_m_rx.sv`.
- `SPIM-SPEC-012` — register naming is still inconsistent between the map, the
  section headings and the interrupt equation.


## Verification Cross-Reference

Each requirement's **Verified by** column lists the verification items that cite it. `docs/tools/trace.py` generates it from the verification plan; the full matrix is in [Traceability](../../verification/traceability.md).

See [SPI master verification plan](verification.md) for the full item definitions and test list.
