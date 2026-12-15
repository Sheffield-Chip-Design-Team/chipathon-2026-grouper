# Waiver: max slew and max capacitance (#49)

**Layout:** `ace_hz_hzfix_signoff` (`final/` on `main`, bridged GDS sha256 `09d24a30…`).
**Decision:** waived for submission, 2026-12-15, by the team.

## What is waived

LibreLane's checker counts slew and capacitance against design-wide limits that
`librelane/classic/grouper_chip_core.sdc` sets on the whole design: **3 ns** max
transition and **0.2 pF** max capacitance. Against those, the sign-off run (10441)
reports at `max_ss_125C_3v00`:

| Check | Violators | Worst | Where |
|---|---|---|---|
| Max slew (3 ns) | 23 | 4.02 ns | Hazard3 data nets (`decode_u`, `regs`, `u_dm`) and two slew buffers; 5 clock pins at 3.00–3.02 ns, 3 of them SRAM `CLK` |
| Max cap, clock tree (0.2 pF) | 80 | 1.10 pF | `clkbuf_*` outputs. The team policy (`a446202`) already holds these to the library's own limit (`clkbuf_4` 1.42 pF up to `clkbuf_16` 5.65 pF) |
| Max cap, data nets (0.2 pF) | 29 | 0.248 pF | mostly `wire*` repair buffers |

The `nom_tt` and `min_ff` corners have fewer violators.

## Why it is safe

1. **Every pin meets the cell library's own limits at all three corners.** Job 10464
   re-ran OpenSTA on the sign-off netlist and SPEF with the design-wide limits taken
   out of the SDC, leaving only the `max_transition`/`max_capacitance` in the
   liberty files (`drv_lib.sh` in `scripts/`):

   | Corner | Violators | Tightest slew pin (slew / limit) | Tightest cap pin (cap / limit) |
   |---|---|---|---|
   | max_ss_125C_3v00 | 0 | SRAM[1] `CLK`: 3.02 / 7.09 ns | `u_dm._1161_/ZN`: 0.01 / 0.08 pF |
   | nom_tt_025C_3v30 | 0 | SRAM[1] `CLK`: 1.52 / 3.18 ns | `u_dm._1161_/ZN`: 0.01 / 0.09 pF |
   | min_ff_n40C_3v60 | 0 | SRAM[1] `CLK`: 0.88 / 1.75 ns | `u_dm._1161_/ZN`: 0.01 / 0.10 pF |

   The library limits are the range the cell timing is characterised over. The
   0.2 pF / 3 ns figures are a margin policy, not a characterisation limit.
2. **Timing is met with these slews.** STA propagates the actual slews and loads:
   setup +0.155 ns at max_ss, hold met at every corner (sign-off 10441, re-checked
   on the bridged GDS's extraction in 10452).
3. **Gate-level boot passes** on this netlist with flops powered up at random (10451, 4/4).
4. **The clock runs at 10 MHz** (100 ns period), so a slow edge of a few ns on a data
   net costs little of the cycle.

## What remains a risk

- Silicon margin at the slow corner is small: +0.155 ns setup. A slow edge also
  draws more short-circuit current and is more open to crosstalk. Neither is modelled
  beyond what OpenSTA does with SPEF coupling.
- The slew ECO that removed most slew violators cost about 2.3 ns of setup, so
  closing the rest by ECO would have broken timing. A fix means a new PnR run.

## Evidence

| Job | What |
|---|---|
| 10441 | LibreLane sign-off: `signoff_metrics.json`, `eco_10441_summary.txt` |
| 10452 | DRC, LVS and STA from the bridged GDS: `recheck_10452_summary.txt` |
| 10451 | Random-init gate-level boot, 4/4 pass |
| 10464 | Library-limit slew/cap check: `drv_lib_10464.txt` |
