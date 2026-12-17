# ahb_spi_m: a read consumes a TX byte queued for a later write, and that write then hangs

Labels: bug

## Body

**Block:** SPI master. **Found:** 17 Dec 2026 in the adversarial review of the fixes above. **Tracker:** SPIM-ISSUE-041.

### What happened
Push two bytes, start a two-byte write, push a third byte for a later write, run a read, then start a one-byte write: the last write stalled forever with `CS_N` low.

### Root cause
After a write, `tx_hold` keeps prefetching from the TX FIFO, so the byte pushed for the next write sits in `tx_hold`. `data_load` was not gated on direction, so the read's data phase "consumed" it on entry. The next write found nothing to send and waited.

### Impact
The driver pushes exactly the write's length and flushes before reads, so it does not hit this.

## Closing comment

Fixed in <COMMIT-B>. `data_load` only fires in write data phases.

Verification: `test_read_keeps_queued_tx_byte` (hangs on the old logic, passes on the new).
