---
title: "QSPI controller"
---

`hw/rtl/qspi/ahb_qspi.sv` (register wrapper and memory window) and `hw/rtl/qspi/qspi.sv` (transaction engine) run
single-bit SPI or four-bit QPI transactions with an arbitrary opcode. There are two chip selects, one for an APS6404L
PSRAM and one for a N25Q032A NOR flash. The pins reach pads 8–14 through the [GPIO mux](../gpio/index.md).
[Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  AHB([registers 0x8000_5000]) --> R[ahb_qspi<br/>CTRL CMD STATUS ADDR DATA MEMCFG]
  WIN([memory window 0x8002_0000, 8 MiB]) --> R
  R -- "START / window checks:<br/>busy, mode, tCEM, address, NOR protection" --> E[qspi.sv engine<br/>CMD > ADDR > DUMMY > DATA]
  E -- "sck (pad 8)" --> P([pads])
  E -- "ce_n[0] PSRAM (pad 9), ce_n[1] NOR (pad 10)" --> P
  E <-- "sio[3:0] + oe (pads 11-14)" --> P
  E -- "read word" --> R
  R -- irq 4 --> CPU([Hazard3])
```

One engine serves two clients: the `CMD` register and the memory window. An owner bit records which one started the
transfer in flight, so a window access that arrives while a manual command runs waits for it, and the manual
command's `DONE`, `RX_VALID` and `DATA` are never taken by the window.

## A manual transaction

One `START` runs one transaction: an opcode, then optionally a 24-bit address, `DUMMY` cycles and a 32-bit data word
through `DATA`.

| Phase | Enabled by | Width |
| --- | --- | --- |
| command | always | `OPCODE`, 8 bits |
| address | `ADDR_EN` | `ADDR[23:0]`, 24 bits |
| dummy | `DATA_EN` and `DUMMY` ≠ 0 | `DUMMY` SCK cycles |
| data | `DATA_EN` | 32 bits; `DIR` 0 sends `DATA`, 1 receives into `DATA` |

With `QUAD_MODE` = 0 data goes out on `SIO0` and comes back on `SIO1`, one bit per SCK, and `SIO2`/`SIO3` are driven
high while chip select is low: on the NOR they are WP# and HOLD#, and a floating HOLD# pauses the device. With
`QUAD_MODE` = 1 every phase uses `SIO[3:0]`, four bits per SCK. `TARGET` picks the chip select: 0 the PSRAM
(`CE_N[0]`), 1 the NOR flash (`CE_N[1]`). SCK runs at f<sub>clk</sub> / (2 × (`CLKDIV` + 1)), 5 MHz at the reset value,
in SPI mode 0 or 3. In both modes the device samples on the rising edge, and data is launched half a period before
it. Between transactions chip select stays high for at least one full SCK period.

## The memory window

Loads and stores to the 8 MiB from `0x8002_0000` become transfers to the device `MEMCFG.TARGET` selects: a write
is `0x02`; a read is `0xEB` with `MEMCFG.DUMMY` wait cycles in QPI, or `0x03` in single-bit mode. Byte, halfword and
word accesses are supported. The access stalls the bus until its data is on the wire or back. A sequential access
issued while the previous one completes continues the same transaction (no new opcode or address) until the stream
has run `STREAM_MAX_CYCLES` (48) cycles; then chip select goes high and the next word starts a new transaction.

`MEMCFG` is separate from `CMD` on purpose: a manual command to the NOR does not move the window off the PSRAM or
change its wait cycles. The window reads `CTRL` and `MEMCFG` when the access starts, after any register write that came
before it on the bus has landed.

## Running code and debugging

Hazard3 has one bus port, so instruction fetches reach the window like loads and stores, and code in the PSRAM runs
from there once the PSRAM is in QPI mode. A whole image can boot from the PSRAM with the unchanged ROM: the host sets
up the QSPI through the bootloader ([Booting from the PSRAM](../../software/bootloader.md#booting-from-the-psram)). Fetches are word reads;
sequential ones stream, and any jump or data access between them starts a new transaction. There is no instruction
cache and no `fence.i` (Hazard3 is built without Zifencei); the prefetch buffer is discarded on the jump, so code can
be called straight after it is copied. `sw/tests/test_qspi_xip.c` runs a routine from the PSRAM that loops, stores to
RAM, calls into RAM and returns, and loads from the window.

Code in the PSRAM runs about 30 times slower than in RAM: each fetch is a QPI read of about 37 cycles on average,
and the bus stalls for it. `sw/tests/test_qspi_bench.c` measures this (loop 268 against 8,755 cycles, a compiled
CRC-32 2,255 against 61,159). Put code that has to be fast in RAM, copied there at run time if need be. A faster SCK
and a window cache were measured and not taken; see
`reports/qspi_review_16_12_2026.md` in the repository.

The debugger reaches the window through the debug module's System Bus Access, with the hart running or halted. A
window access the block refuses returns `sberror` = 2 (bad address) and sets `CFG_ERR`, like a CPU access.
`sw/tests/test_qspi_dbg.c` covers both.

## tCEM: PSRAM timing rules

The APS6404L may hold CE# low for at most tCEM = 8 µs, 80 cycles at 10 MHz, so that it can refresh. Every PSRAM
command therefore runs at `CLKDIV` 0. A command with an address or data phase must also be QPI, with at most
`PSRAM_MAX_DUMMY` (8) wait cycles. Bare opcodes (`0x35`, `0x66`, `0x99`, `0xF5`) may be single-bit. For scale: a
single-bit 32-bit read is 64 SCK (12.8 µs even at `CLKDIV` 0), and a QPI read at `CLKDIV` 1 is 88 cycles. The NOR has
no such limit.

**The guarantee is in clock cycles, so it needs f<sub>clk</sub> ≥ 8.5 MHz.** The `tcem` formal task proves that CE#[0]
is low for at most 68 `HCLK` cycles, whatever the configuration or access pattern, and the `cover` task reaches 68
(`COVER_PSRAM_MAX`), so 68 is the exact worst case. 68 cycles are 6.8 µs at 10 MHz, 6.92 µs at 9.8304 MHz, 8 µs at
8.5 MHz, 8.5 µs at 8 MHz and 17 µs at 4 MHz. The longest window seen in simulation is 55 cycles
(`test_memory_mapped_stream_respects_tcem`). So the PSRAM is within tCEM from 8.5 MHz up to the 10 MHz sign-off
frequency, which includes the 9.8304 MHz crystal. At a lower clock the PSRAM may lose data while CE# is held; a pass
there does not show it is within its specification.
Neither the simulation model (`hw/tb/models/aps6404l.py`) nor the cocotb tests check tCEM against time.
`STREAM_MAX_CYCLES` is a synthesis parameter, so this cannot be changed from firmware.

Reading at `CLKDIV` 0 needs the SIO pads' input synchronisers bypassed (`GPIO_SYNC_EN_N`): through them, read data
arrives after the sample point. The bypassed path is timed in `librelane/classic/grouper_chip_core.sdc`, against a
clock generated on the SCK pad.

## Checks and errors

A refused `START` is answered OKAY on the bus. It sets a `STATUS` flag, raises the error interrupt if `IE_ERR` is set,
and leaves `CMD` unchanged:

| Condition | Flag |
| --- | --- |
| a transaction is already running or starting | `CFG_ERR` |
| `CPOL` ≠ `CPHA` (only modes 0 and 3) | `CFG_ERR` |
| PSRAM target and `CLKDIV` ≠ 0 | `CFG_ERR` |
| PSRAM target, address or data phase, `QUAD_MODE` = 0 | `CFG_ERR` |
| PSRAM target, data phase, `DUMMY` > 8 | `CFG_ERR` |
| PSRAM target with `ADDR_EN` and `ADDR[23]` set (the APS6404L has 23 address bits) | `ADDR_ERR` |
| NOR target, `FLASH_WRITE_EN` clear, and a writing data phase or an opcode outside the read-only set | `WRITE_BLOCKED` |

The read-only NOR set is `0x03 0x0B 0x3B 0xBB 0x6B 0xEB` (reads), `0x9E 0x9F 0xAF 0x5A` (IDs, SFDP),
`0x05 0x70 0x85 0x65 0xB5` (status and configuration reads), `0x4B 0xE8` (OTP and lock reads), `0x04` (write disable),
`0x66 0x99` (reset). Erase, program, register writes and write enable need `FLASH_WRITE_EN`.

An access the block cannot perform gets the two-cycle AHB ERROR:

- a register access that is misaligned or past `MEMCFG`;
- a window access that is misaligned, writes the NOR (`WRITE_BLOCKED`), is past the NOR's 4 MiB (`ADDR_ERR`), or
  breaks the mode or tCEM rules above (`CFG_ERR`).

A `CTRL` write while a transaction runs or starts is ignored and sets `CFG_ERR`. The engine stays busy for a few
cycles after a window access returns (FINISH, then the chip-select high time). The driver's `qspi_config()` and
`qspi_command()` wait for `BUSY` to clear first.

## PSRAM bring-up

The APS6404L powers up in single-bit SPI mode. Firmware sends the bare opcode `0x35` (Enter Quad Mode) to the PSRAM
with `QUAD_MODE` = 0 and `CLKDIV` = 0, and no address or data. When that transaction completes, `STATUS.INIT_DONE` sets and firmware
switches to `QUAD_MODE` = 1. A later Reset (`0x99`) or Exit Quad Mode (`0xF5`) to the PSRAM returns the device to SPI
mode and clears `INIT_DONE`.

A reset of the SoC does not reset the PSRAM: after the reset pin, a debugger reset or a reload through the bootloader
with the board still powered, it is still in QPI. There the single-bit `0x35` arrives as a 4-bit command (`0xCC`,
`0xCE`, `0xEC` or `0xEE`, as SIO2/3 are driven high), which the device happens to ignore, and `INIT_DONE` would set
anyway. So bring-up first sends Exit Quad Mode in QPI (`QUAD_MODE` = 1, bare `0xF5`): a PSRAM in QPI leaves it, and one
in SPI mode sees two clocks of it and ignores them. The driver's `qspi_psram_enter_qpi()` does the whole sequence, and
the `qspi_*` firmware tests and the bootloader's PSRAM boot (`psram_bringup()` in `hw/tb/tb_utils/bootloader.py`) use
it. `sw_qspi_xip` starts the PSRAM model in QPI to cover this.

Board: every GPIO pad resets to an input, so nothing drives either chip select until firmware hands pads 8–14 to the
QSPI. Fit pull-ups on pads 9 (`CE_N[0]`, PSRAM) and 10 (`CE_N[1]`, NOR): the APS6404L needs CE# high from power-up
(datasheet section 8.4), and a floating NOR select could let the NOR drive SIO during PSRAM reads. Firmware routes
pad 10 to the QSPI even when only the PSRAM is used, so the controller then holds it high.

## Registers

| Offset | Register | Fields |
| --- | --- | --- |
| `0x00` | `CTRL` | `CPHA`[0], `CPOL`[1], `QUAD_MODE`[2], `FLASH_WRITE_EN`[3], `IE_DONE`[4], `IE_ERR`[5], `CLKDIV`[15:8]; reset 0 |
| `0x04` | `CMD` | `START`[0] (reads 0), `DIR`[1], `ADDR_EN`[2], `DATA_EN`[3], `TARGET`[4], `DUMMY`[15:8], `OPCODE`[23:16] |
| `0x08` | `STATUS` | `BUSY`[0], `INIT_DONE`[1], `DONE`[2], `RX_VALID`[3], `CFG_ERR`[4], `WRITE_BLOCKED`[5], `ADDR_ERR`[6]; bits 2–6 write-1-to-clear |
| `0x0C` | `ADDR` | `ADDR`[23:0] |
| `0x10` | `DATA` | the 32-bit word to send, replaced by the received word when a manual read completes |
| `0x14` | `MEMCFG` | window `TARGET`[0] (0 PSRAM, 1 NOR), window read `DUMMY`[15:8]; reset PSRAM, 6 |

`CTRL.QUAD_MODE` is global: the PSRAM and the NOR are used in the same mode, so in QPI the NOR has to be in its
4-4-4 mode too. The `irq` output combines `DONE` & `IE_DONE` with the error flags & `IE_ERR`, and drives
Hazard3's `irq[4]`.
