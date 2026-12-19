# ahb_spi_m: CS_N setup to the first SCK edge was not a half period (SPIM-ISSUE-025 not fully met)

Labels: bug

## Body

**Block:** SPI master (`hw/rtl/spi_m/spi_m_core.sv`). **Found:** 17 Dec 2026. **Tracker:** SPIM-ISSUE-025, closed earlier as fixed.

### What happened
The SCK divider (`clk_div_prog`) kept counting while idle, so the first SCK edge after `CS_N` fell came anywhere from one `HCLK` to a half period later, depending on where the counter happened to be. At `CLKDIV` 2 it could be one `HCLK`.

## Closing comment

Fixed in 68b2e4a. The shared `clk_div_prog` is replaced in the SPI master by an inline counter of the same width that is held at `CLKDIV` while SCK is not running (`sck_active`), so the first edge is always `CLKDIV`+1 `HCLK` (a half period) after `CS_N` falls. The UART still uses `clk_div_prog`.

Verification: CS-setup check in `test_rp2040_wire_timing` (modes 0/3, `CLKDIV` 0/1/7) and in the data-first case of `test_first_phase_not_cmd`.
