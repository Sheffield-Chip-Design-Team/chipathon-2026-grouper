# ahb_spi_m: CPHA=1 is wrong on the wire (mode 3 slaves read every byte one bit early); the testbench monitor shared the mistake

Labels: bug

## Body

**Block:** SPI master and its block testbench (`hw/tb/spi_m/spi_m_utils.py`). **Found:** 17 Dec 2026 while fixing SPIM-ISSUE-034/035. **Tracker:** SPIM-ISSUE-036.

### What happened
- With CPHA=1 each bit was valid at the leading edge, but a CPHA=1 slave samples on the trailing edge. A mode-3 slave read `A5 3C` as `4A 78`.
- MISO was captured on the edge where the slave launches the next bit.
- `SpiMonitor` sampled on the leading edge whatever CPHA was (effectively mode 2 for CPOL=1), so it agreed with the RTL and `test_mode3` passed.

### Why it was missed
The reference model and the design made the same wrong assumption. Firmware only uses mode 0.

## Closing comment

Fixed in 68b2e4a:
- RTL: every bit retires, and MISO is captured, on the trailing edge of its SCK period in both modes; in CPHA=1 MOSI changes on the leading edge.
- Testbench: `SpiMonitor` follows the standard CPHA definition (sample on the leading edge for CPHA=0, trailing for CPHA=1; MISO launched on the other edge). `test_mode3` now fails on the old RTL.
- Measured with a standalone trace bench: all four CPOL/CPHA combinations × `CLKDIV` 0/1/2 carry `A5 3C` correctly.
- Formal: mode-3 byte cover (`SPIM_COVER_BYTE_MODE3`) reached at step 47.
