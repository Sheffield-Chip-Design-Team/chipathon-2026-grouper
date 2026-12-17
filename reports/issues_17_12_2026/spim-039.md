# ahb_spi_m: UNDERRUN is set by every write of three or more bytes, even with the TX FIFO full

Labels: bug

## Body

**Block:** SPI master. **Found:** 17 Dec 2026 by `test_first_phase_not_cmd`. **Tracker:** SPIM-ISSUE-039.

### What happened
`IRQ_STATUS.UNDERRUN` ("a TX byte was needed and the FIFO was empty") was set by ordinary writes whose bytes were all queued before START.

### Root cause
`tx_underrun` was the SCK stall itself, which is high for the two-cycle refill of `tx_hold` after every byte load, FIFO full or not.

### Why it was missed
The SoC test (`sw/tests/test_spi_m.c`) checks that no error bit is set, but the driver clears `IRQ_STATUS` at the start of every call, so the read that follows the write cleared the flag before the check.

## Closing comment

Fixed in <COMMIT-B>. `tx_underrun` now also requires the TX FIFO to be empty with no read in flight (`tx_stall && !tx_hold_valid && tx_empty && !fifo_read_r`).

Verification: `test_first_phase_not_cmd` checks that queued writes leave `UNDERRUN` clear and that a write which waited for its bytes sets it. A mutant restoring the old definition fails (`IRQ_STATUS` 0x3).
