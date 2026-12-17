# ahb_spi_m: MOSI changes on a sampling edge at CLKDIV 0; mode 0 sets each bit up only one HCLK early

Labels: bug

## Body

**Block:** SPI master (`hw/rtl/spi_m/spi_m_tx.sv`). **Found:** 17 Dec 2026, `test_rp2040_wire_timing` (V-SPIM-CHK-003). **Tracker:** SPIM-ISSUE-034.

### What happened
- At `CLKDIV` 0, once per byte MOSI changed on the same `HCLK` edge as a sampling (rising) SCK edge. In mode 0 the next byte's MSB was driven on the rise that samples the previous LSB; in mode 3 the LSB was driven on the rise that samples bit 6. A slave saw zero setup or hold on that bit.
- In mode 0, at every divider, each bit was launched only one `HCLK` before its sampling edge instead of a half SCK period.

### Root cause
The shift register was combinational to MOSI and advanced on the sampling edge, so the next bit appeared as the current one was being sampled. Nothing kept MOSI stable for a half period either side of a rising edge.

### Impact on silicon (`final/` predates the fix)
Firmware uses mode 0 at `CLKDIV` 1, which gives one `HCLK` (100 ns at 10 MHz) of setup; the APS6404L needs 2 ns. Mode 3, or `CLKDIV` 0, can corrupt a bit per byte.

## Closing comment

Fixed in 68b2e4a. Every bit retires on its SCK period's trailing edge; MOSI is registered (`shift_reg` with `REGISTERED_OUT`) and changes only together with an SCK edge: the trailing edge in CPHA=0, the leading edge in CPHA=1 (`mosi_q`). Every bit now has a half SCK period of setup and hold at every divider.

Verification:
- `test_rp2040_wire_timing` decodes the bytes on rising edges and requires half-period MOSI setup and hold in modes 0/3 at `CLKDIV` 0, 1 and 7; `test_mode0_div0_byte_hold` pins the byte boundary at `CLKDIV` 0. Both fail on the old RTL and pass on the new (SPI master suite 37/37 at FIFO depths 2, 4 and 8).
- Formal (`hw/formal/spi_m/ahb_spi_m.sby` soc/generic, k-induction): `SPIM_WIRE_MOSI_SCK_LOW`, MOSI never changes on a rising edge or while SCK is high.
