# s8 hold + antenna ECO, then signoff (jobs 10581, 10582)

Date: 2026-12-17 (jobs run 2026-12-16 to 2026-12-17)

Base: current origin/main (a2069aa) + diode/PDN guard + corrected derate + s8 CTS profile (clkbuf_8, no dummy loads, 40 sinks / 120 um).

## What was added to the ECO flow
- `timing_eco.tcl`: `ECO_HOLD_ONLY=1` (repair hold only, keep sizing), `ECO_USE_SPEF=1` + `ECO_SPEF_<corner>` (seed repair from extracted parasitics), `ECO_SAVE_PRE_DPL=1`.
- `antenna_eco.tcl`: fail with a clear message if a diode instance cannot be created (name clash with an earlier ECO; use a unique `ECO_NAME_BASE` per round). Job 10575 died on this.
- `run_hold_eco.sh`: hold ECO -> antenna ECO -> extracted STA in 3 corners, repeated up to 3 rounds. `run_signoff7.sh`: signoff on the chosen layout with the SS check at 7 MHz.

## Results
Round 1 of job 10581 met hold in all corners (TT +0.65, FF +0.25, SS +1.65 ns), 0 antenna pins, 0 route DRC. SS setup at 8 MHz was -1.12 ns, so the SS target is 7 MHz.
Round 2 (hold margin 0.8) crashed in detailed routing (DRT-0206, net gpio_5_OE) and was dropped.

Job 10582 signoff (SS at 7 MHz): setup TT +26.6 / FF +27.9 / SS +16.7 ns; hold TT +0.65 / FF +0.25 / SS +1.64 ns; LVS 0, Magic DRC 0, route DRC 0, antenna 0. Stdcell area 836,066 um2. KLayout DRC was skipped by the flow. Max-slew and max-cap warnings remain in all corners.

## Known open items
- SS limit is ~7.9 MHz. Worst path: CPU core -> interconnect -> u_spi_m (HWDATA -> cfg_error_access -> HREADYOUT) -> HREADY mux -> CPU regs. QSPI has the same HWDATA -> HREADYOUT pattern (start_blocked_flash). UART, GPIO, SPI slave do not.
- TT fmax is ~16 MHz as built (frontend -> regs, ~62 ns); 20 MHz TT untested.
- IO_DELAY_CONSTRAINT is LibreLane's default (20% of period), not a PDK value; I/O paths are not critical.
