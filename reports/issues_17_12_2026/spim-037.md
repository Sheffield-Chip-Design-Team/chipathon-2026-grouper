# ahb_spi_m: a data phase entered before its first byte arrived sent 0x00 and shifted every byte one place late

Labels: bug

## Body

**Block:** SPI master (`spi_m_tx.sv`). **Found:** 17 Dec 2026 by the new `test_first_phase_not_cmd`; present before the 034–036 fix. **Tracker:** SPIM-ISSUE-037.

### What happened
- A data-only write (no command or address phase) of `C3 5A 81 7E` went out as `00 C3 5A 81`.
- A one-byte transfer did not stall at all and sent only `00`.
- The same path is taken by a command-first write whose bytes are pushed after the command phase ends.

### Root cause
The TX FIFO's read data is registered, so a one-entry holding register (`tx_hold`) is refilled two cycles after it empties. The shift register was loaded from `tx_hold` on entry to the data phase whether or not it held a byte. For a data-only descriptor the refill cannot start before START, so the entry load always took the empty register. SCK then stalled until the refill, but the real byte was only loaded at the next byte boundary. Every existing test led with a command byte and filled the FIFO first, which gives the refill eight SCK periods.

## Closing comment

Fixed in <COMMIT-B>. If the data phase is entered with `tx_hold` empty, the entry load is skipped (`load_pending`) and done as soon as the byte arrives (`late_load`). SCK stays stopped with `CS_N` low meanwhile, and the divider restarts from the late load (`sck_restart`), so the first bit still gets a half period of setup.

Verification:
- `test_first_phase_not_cmd`: data-only writes in modes 0/3 at `CLKDIV` 0/1 under the full wire-timing checks, plus a command-first write whose bytes are pushed after the command phase. Fails on the old RTL (`00 C3 5A 81`), passes on the new.
- Formal: invariant `SPIM_INV_LOAD_PENDING`, cover `SPIM_COVER_LATE_LOAD`; the MOSI wire property was restated as "MOSI changes only while SCK is low" (`SPIM_WIRE_MOSI_SCK_LOW`), since the late first bit legitimately appears while SCK rests low.
