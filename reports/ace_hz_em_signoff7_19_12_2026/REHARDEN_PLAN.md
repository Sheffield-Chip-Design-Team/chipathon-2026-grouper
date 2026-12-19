# Re-harden plan after the Codex adversarial review (19 Dec 2026)

The review ran against `main` on `work/qspi-tapeout` (`ace_hz_em_signoff7`, = `final/`). Its verdict was
"needs attention". This page lists, for each finding, what has been done, what an RTL change would be, and
what the re-harden has to do. **No RTL has been changed.** Every RTL item below waits for a team decision.

## Status per finding

| # | finding | done in this round | left for the re-harden |
|---|---|---|---|
| 1 | Electrical limits waived; 36 data pins beyond the max_ss tables | – | constraints and headroom, see "Physical" |
| 2 | IR/EM stress case leaves bank 1 idle | `em_psm_entry.tcl` gets `SRAM_BANK=0\|1\|alt` and `SRAM_WRITE`; six cases run on signoff7 (`NOTES.md`, "SRAM activity"). Worst static IR 20.4 mV (bank 1, all writes); EM 0.80-0.92×, Metal1 ≤ 0.22×; all pass | rerun every case on the new layout |
| 3 | Droop hold leaves out the capture requirement | `dyn_ir_hold.py` now re-reads each flop's hold/removal time at its drooped supply, and bounds the SRAM pins with a proxy; `dyn_ir_fit.py` makes the tables (it was only in a scratch folder). Still met at the measured droop, +0.20 ns, now set by SRAM `CEN` | hold margin on SRAM `CEN`/`WEN` paths; see "Physical" |
| 4 | Full-SDF CVC runner passes with annotation errors | `run_cvc.sh` now fails on simulator exit status, any `FAIL`, any simulator error, any timing violation, a missing annotation summary, or any SDF diagnostic not in `sdf_allowlist.txt` with its exact count. New `badsdf` negative control (half an SDF must be rejected). The SRAM model copy gets the two missing `A[9]` `$setup` checks, so the 32 `A[9] SETUP` diagnostics are gone, not waived. Run on signoff7: zero-delay, max_ss and min_ff pass with exactly the 2 allowlisted `mux2_2` diagnostics and 0 timing violations (the new `A[9]` setup checks included); `neg` (376 violations) and `badsdf` (4 diagnostics) are both rejected | extend CVC beyond the ROM greeting (see "Verification") |
| 5 | Manufacturing closure (density, latch-up) left to the organisers | – | stays with the organisers; see "Fab checks" |
| 6 | UART TX flush can send `0x00` | documented; driver waits for `tx_empty && !tx_active` before `init_uart` reconfigures; formal model checks the FIFOs | RTL fix A below, if chosen |
| 7 | `dmihardreset` can replay the interrupted DMI access | proved (`hr_prove`, unbounded) under TCK ≤ clk; documented; OpenOCD never issues it | RTL fix B below, if chosen |

## RTL changes for decision

### A. UART: keep the accepted byte through a TX flush (recommended if any RTL is reopened)

**Problem.** `uart_tx` pops the FIFO at IDLE → START (`fifo_read`) and loads the shift register one bit time
later, at START → DATA, from `small_sync_fifo.rdata`. A flush during the start bit clears `rdata`, so the
frame that already started is sent as `0x00`. Firmware can avoid it (the driver now does); a careless
application cannot.

**Fix, local to `hw/rtl/uart/uart_tx.sv`.** Capture `fifo_rdata` into a local 8-bit register in the cycle
after `fifo_read` (when `rdata` is valid and before a flush can clear it), and load the shift register from
that register instead of from `fifo_rdata`. `fifo_read` is already gated with `!flush_tx_fifo`, so a flush in
the pop cycle itself still cancels cleanly.

- Size: 9 flops (8 data, 1 `fifo_read_q`), about 10 lines. Only the UART TX instance changes.
- Not the alternative of removing the clear from `small_sync_fifo`: that changes all six FIFOs (UART, SPI
  master, SPI slave; TX and RX), and the spi_s/spi_m reads of `rdata` after a flush would need re-proving.
- Verification: the UART formal model (`hw/formal/uart`), whose `KNOWN_TX_FLUSH_ZERO` cover turns into an
  assertion that the frame carries the popped byte; `ahb_uart_directed` and `ahb_uart_pyuvm`; LEC and GLS
  after the re-harden as usual.
- Risk: low. The mask ROM's bootloader is unaffected (it does not flush with a frame in flight).

### B. JTAG: make `dmihardreset` cancel the in-flight DMI access (not recommended)

**Problem.** `dtmcs.dmihardreset` resets the core-clock side of the APB bridge but not the JTAG side
(`dmi_busy` stays set). An access in flight can then be repeated, or its response lost. The proof shows the
bridge is safe whenever no access is in flight at the hard reset, with TCK no faster than the core clock.

**Fix.** Reset the JTAG-side request toggle and `dmi_busy` in the same TCK cycle as `dmihardreset_req`, and
hold the core side in reset until the JTAG side's toggle is seen settled.

- Size: Hazard3 vendor RTL (`hazard3_jtag_dtm_core`, `hazard3_apb_async_bridge`), about 20 lines across two
  clock domains, with a new reset-crossing to prove.
- Risk: higher than the problem. OpenOCD 0.12 never issues `dmihardreset` (it uses `dmireset`), the
  bring-up guide says not to, and the existing proof covers the safe use. Recommendation: leave the RTL and
  keep the documented restriction.

### C. Area headroom (only if the re-harden cannot close at 87 % utilisation)

The re-harden needs free sites for repair buffers (finding 1). The slot is fixed at 1620 × 1620 µm, so space
can only come from area. Candidates, in order of how little they change the chip; each needs a synthesis-only
run to measure before deciding:

| candidate | what changes | software impact |
|---|---|---|
| Hazard3 `BREAKPOINT_TRIGGERS` 2 → 1 | one hardware breakpoint instead of two | debugger only |
| Hazard3 `CSR_COUNTER` 1 → 0 | no `mcycle`/`minstret` | firmware timing code and `start_irq_rv32e.S` use them; needs changes |
| none | – | – |

Standard-cell area today: 881 k µm², of which Hazard3 is 351 k (40 %) and unnamed repair/CTS buffers 198 k
(22 %). Most of the repair area is what the tighter limits will add to, so freeing 3-5 % of the core matters
more than any single block.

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
2. **Headroom.** Sweep `PL_TARGET_DENSITY_PCT` 64-68 with the limits above before any RTL area change. The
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
