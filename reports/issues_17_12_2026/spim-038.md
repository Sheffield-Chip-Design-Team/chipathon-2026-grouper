# ahb_spi_m: an address-first transfer sent 0x00 as its first address byte

Labels: bug

## Body

**Block:** SPI master. **Found:** 17 Dec 2026 by `test_first_phase_not_cmd`. **Tracker:** SPIM-ISSUE-038.

### What happened
With no command phase, `ADDR` = `0x1234_5678` and two address bytes, the wire carried `00 78` instead of `56 78`.

### Root cause
On START, `addr_shift` is left-aligned from `ADDR` on the same clock edge that the shift register loads its first byte from `addr_shift[31:24]`, so that load read the stale register. After a command phase the alignment has long finished, which is why no test saw it.

## Closing comment

Fixed in <COMMIT-B>. On entry to the address phase straight from IDLE, the first byte is taken from `ADDR` itself (`addr[8*addr_bytes +: 8]`).

Verification: the address-only case of `test_first_phase_not_cmd`, modes 0 and 3.
