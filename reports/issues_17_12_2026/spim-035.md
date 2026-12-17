# ahb_spi_m: in mode 3 the last bit's sampling edge coincides with CS_N rising

Labels: bug

## Body

**Block:** SPI master. **Found:** 17 Dec 2026, `test_rp2040_wire_timing`. **Tracker:** SPIM-ISSUE-035.

### What happened
In mode 3 the SCK rise that samples the last bit came on the same `HCLK` edge as `CS_N` deasserting, at every `CLKDIV`. A slave that stops sampling on deselect can lose the last bit of every transfer.

### Root cause
The FSM went from the last data bit straight to `ST_DONE`/`ST_IDLE`; SCK returned to its idle (high) level, which in mode 3 is the sampling edge, in the same cycle `CS_N` rose.

## Closing comment

Fixed in 68b2e4a. A new state, `ST_HOLD`, keeps `CS_N` low for a half SCK period after the last edge (`CS_N` hold = `CLKDIV`+2 `HCLK`).

Verification: `test_mode3_last_edge_at_deselect` (was `expect_fail`, now a normal test) and the CS-hold check in `test_rp2040_wire_timing`; formal `SPIM_WIRE_CS_HOLD` (SCK still for the two cycles before `CS_N` rises). The old RTL fails both.
