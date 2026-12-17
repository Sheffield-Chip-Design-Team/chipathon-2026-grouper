# ahb_spi_m: a CMD or CTRL store in the cycle after START rewrites the transfer that is starting; BUSY reads 0 in that cycle

Labels: bug

## Body

**Block:** SPI master (`ahb_spi_m.sv`). **Found:** 17 Dec 2026 by the formal harness (base case, step 11), then reproduced in simulation. **Tracker:** SPIM-ISSUE-040.

### What happened
- START is registered, so for one cycle after the `CMD` store the core is still idle. The busy check (`spi_busy`) let a second `CMD` store land in that cycle: two back-to-back stores sent the first descriptor's opcode `A1`, then the second descriptor's address and data phases, as one transfer.
- A `CTRL` store in that cycle could change the mode or divider under the starting transfer.
- `STATUS.BUSY` read 0 in that cycle, so a poll straight after START could exit before the transfer ran.

### Impact
The current driver waits for `TXN_COMPLETE` and never issues two START stores back to back, so it is not affected. Any firmware that stores `CMD` twice in a row, or polls `BUSY` immediately after START, is.

## Closing comment

Fixed in <COMMIT-B>. `xfer_busy = spi_busy || spi_start` drives `STATUS.BUSY` and the refusal (with `CFG_ERR`) of `CTRL` and `CMD` writes.

Verification:
- `test_cmd_store_behind_start`: two pipelined `CMD` stores send only the first (old RTL: `A1` followed by eight more bytes), `CFG_ERR` is set, `CMD` reads back the first descriptor, and a `STATUS` read in the START cycle reports `BUSY`.
- Formal: `SPIM_DESC_STABLE`, the descriptor, CPOL and `CLKDIV` cannot change from START until the core is idle. The old logic fails it at step 11; the new passes by k-induction.
