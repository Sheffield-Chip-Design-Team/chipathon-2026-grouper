# Re-harden plan after the Codex adversarial review (19 Dec 2026)

The review ran against `main` on `work/qspi-tapeout` (`ace_hz_em_signoff7`, = `final/`). Its verdict was
"needs attention". This page lists, for each finding, what has been done and what the re-harden has to do.

**The re-harden does not change the RTL** (decided 19 Dec 2026). It rebuilds the layout from the RTL
already in `final/` (`hw/rtl` and `sw/boot` unchanged since `0fd0f71`, the same mask ROM image). The two RTL
faults the review raised are handled in firmware and in the debug procedure instead, see "RTL: no changes"
below. LEC of the new netlist is therefore against the same RTL as today's.

## Status per finding

| # | finding | done in this round | left for the re-harden |
|---|---|---|---|
| 1 | Electrical limits waived; 36 data pins beyond the max_ss tables | – | constraints and headroom, see "Physical" |
| 2 | IR/EM stress case leaves bank 1 idle | `em_psm_entry.tcl` gets `SRAM_BANK=0\|1\|alt` and `SRAM_WRITE`; six cases run on signoff7 (`NOTES.md`, "SRAM activity"). Worst static IR 20.4 mV (bank 1, all writes); EM 0.80-0.92×, Metal1 ≤ 0.22×; all pass | rerun every case on the new layout |
| 3 | Droop hold leaves out the capture requirement | `dyn_ir_hold.py` now re-reads each flop's hold/removal time at its drooped supply, and bounds the SRAM pins with a proxy; `dyn_ir_fit.py` makes the tables (it was only in a scratch folder). Still met at the measured droop, +0.20 ns, now set by SRAM `CEN` | hold margin on SRAM `CEN`/`WEN` paths; see "Physical" |
| 4 | Full-SDF CVC runner passes with annotation errors | `run_cvc.sh` now fails on simulator exit status, any `FAIL`, any simulator error, any timing violation, a missing annotation summary, or any SDF diagnostic not in `sdf_allowlist.txt` with its exact count. New `badsdf` negative control (half an SDF must be rejected). The SRAM model copy gets the two missing `A[9]` `$setup` checks, so the 32 `A[9] SETUP` diagnostics are gone, not waived. Run on signoff7: zero-delay, max_ss and min_ff pass with exactly the 2 allowlisted `mux2_2` diagnostics and 0 timing violations (the new `A[9]` setup checks included); `neg` (376 violations) and `badsdf` (4 diagnostics) are both rejected | extend CVC beyond the ROM greeting (see "Verification") |
| 5 | Manufacturing closure (density, latch-up) left to the organisers | – | stays with the organisers; see "Fab checks" |
| 6 | UART TX flush can send `0x00` | documented; driver waits for `tx_empty && !tx_active` before `init_uart` reconfigures; formal model checks the FIFOs | none: handled in firmware (A below) |
| 7 | `dmihardreset` can replay the interrupted DMI access | proved (`hr_prove`, unbounded) under TCK ≤ clk; documented; OpenOCD never issues it | none: handled in the debug procedure (B below) |

## RTL: no changes

Neither fault needs RTL to be safe in use. Each is described with the fix that would apply if the RTL were ever
reopened for another reason; neither is planned.

### A. UART TX flush sends `0x00`: handled in firmware

**Fault.** `uart_tx` pops the FIFO at IDLE → START and loads the shift register one bit time later from
`small_sync_fifo.rdata`. A TX flush during the start bit clears `rdata`, so the frame already started is sent
as `0x00`.

**Why firmware covers it.** Only software flushes, and only two places do:

- the mask ROM's `init_uart()` (`sw/boot/boot_uart.h`), once at reset, when the transmitter is idle and empty;
- the driver's `init_uart()` (`sw/src/drivers/uart/uart.c`), which now waits for `tx_empty && !tx_active`
  before it writes the control register (commit `4f8af53`; the GLS firmware images pass with it).

**Rules for firmware**, in `docs/system/known-issues.md`: flush or reinitialise the UART only through
`init_uart()`; if an interrupt handler can queue TX data, disable interrupts around the wait and the flush.
Firmware cannot abort a frame in flight cleanly; nothing needs to.

*If the RTL were reopened:* capture `fifo_rdata` into a local register in `uart_tx.sv` the cycle after the pop
and load the shift register from it (9 flops), not a change to the shared `small_sync_fifo`.

### B. `dmihardreset` can repeat the interrupted DMI access: handled in the debug procedure

**Fault.** `dtmcs.dmihardreset` resets the core-clock side of the JTAG-to-core bridge but not the JTAG side, so
an access in flight can be repeated or its response lost.

**Why the procedure covers it.** This is between the debug probe and the debug module; CPU firmware is not
involved. The bridge is proved safe (`hr_prove`, unbounded) when TCK is no faster than the core clock and no
access is in flight. `grouper.cfg` and the bring-up guide say: keep TCK at or below the core clock, recover
with `dmireset` (what OpenOCD 0.12 uses; it never issues `dmihardreset`), and after any hard reset re-read
`sbcs`, `sbaddress0` and `abstractcs` before continuing.

*If the RTL were reopened:* reset the JTAG-side request toggle and `dmi_busy` together with the core side, in
Hazard3's DTM and bridge, with a new reset crossing to prove. Not recommended even then.

### Area

The re-harden needs free sites for repair buffers (finding 1), and the slot is fixed at 1620 × 1620 µm. With
the RTL fixed, the room has to come from the physical side: the density sweep and repair settings under
"Physical". Standard-cell area today is 881 k µm², of which unnamed repair/CTS buffers are 198 k (22 %), so
how repair is constrained matters more than any one block. If the layout cannot close at all, removing
hardware (for example one of Hazard3's two breakpoints) would be a new team decision, not part of this plan.

## Physical (re-harden)

1. **Separate data and clock limits.** Today one design guard (3 ns slew, 0.2 pF cap) applies to both and is
   waived on 751 / 423 pins and nets. For the re-harden:
   - data `MAX_TRANSITION_CONSTRAINT` at or under the max_ss table edge (5.2 ns) with margin, so no pin is
     read by extrapolation; `DESIGN_REPAIR_MAX_SLEW_PCT` and `_CAP_PCT` kept at 10 or more;
   - clock: `CTS_MAX_CAP` and a sink-slew target, not only `CLOCK_TRANSITION_CONSTRAINT` (which sets source
     slew); the SRAM `CLK` pins are at 2.99 ns against a 7.09 ns macro limit, so the target is the standard-cell
     sinks;
   - gate the flow on zero pins beyond the characterised tables at max_ss (a script reading the RCX STA, not the
     LibreLane counts).
2. **Headroom.** Sweep `PL_TARGET_DENSITY_PCT` 64-68 with the limits above. The
   0.2 pF CTS cap tried on `ace_hz_qspi3` added 114 buffers and failed to legalise at 87 %; it needs room.
3. **Hold margin on SRAM enables.** The droop check now puts SRAM `CEN` (`gen_sram[5]`, +0.30 ns sign-off,
   +0.20 ns under droop) as the tightest hold path. Ask for a min_ff hold target that leaves those paths
   ≥ 0.4 ns, or a hold-margin constraint on the SRAM input pins.
4. **Sign-off to redo on the new layout:** STA in three corners with RCX, LVS, DRC (main, antenna; density for
   the record), LEC, GLS with zero-delay and SDF (Icarus and CVC), static and dynamic IR and EM for every SRAM
   activity case, droop hold, and the PDN bridges.

## Fab checks

- **Density** (Metal4/5/Top below 30 %) is die-level fill, with the organisers (#58).
- **Latch-up LU.4c** on the SRAM macros: our manual reading gives 0 but did not reproduce the fab's markers on
  the old macro, so it proves nothing. Only the organisers' fab deck can close it; ask them to run it on the
  re-hardened GDS before the submission freeze.

## Verification and bring-up

- CVC with SDF: today only the ROM greeting. Add the JTAG boot and one firmware image (`uart_echo`) at both
  SDF corners.
- Bring-up rehearsal on the GLS netlist: an image that writes and reads both RAM banks, JTAG recovery after a
  halted core (`dmireset`, not `dmihardreset`), and QSPI at 8.5-10 MHz.
