# ace_hz_em_signoff7: EM-hardened power grid and SRAM edge straps (19 Dec 2026)

`final/` now holds `ace_hz_em_signoff7`. RTL is unchanged since `0fd0f71` (`hw/rtl`, `sw/boot`); the
change from `ace_hz_irqspis_signoff` is all physical:

1. **A re-harden for EM** (`ace_hz_em`, `config_ace_hz.yaml`, density 68 %), then the usual ECO chain.
2. **West supply entry, at 125 °C:**
   - the under-ring Metal2-Metal5 stack, entry straps and bridges;
   - `librelane/classic/eco/ace_pdn_west.tcl`, rounds 1-5.
3. **Via4 fix and a net1800 reroute.**
4. **Supply pins trimmed to the template's twelve fingers** (6 VDD, 6 VSS, Metal2 at x = 0), so power
   enters only where the organisers' ACE DEF puts it.
5. **SRAM edge straps** (`librelane/classic/eco/sram_edge_straps.tcl`):
   - Six 5.04 µm Metal4 straps run over the macros' outer Metal3 supply tabs (VSS x 502.27, VDD 521.43,
     VSS 819.23, VDD 1136.19, VSS 1155.35, VDD 1453.15). Each runs from the net's lowest Metal5 strap to the
     first one above the top macro row.
   - One Via3 array goes on every same-net tab under a strap, 884 arrays in all, plus Via4 to every Metal5
     strap crossed.
   - The SRAM macros themselves are untouched. Before the ECO, most macro/net pairs had 1-5 Via3 arrays;
     after it, VDD has 104-108 per macro column and VSS 74-91.

Chain: `scripts/chain/sram7.sh` (ECO on the signoff4 input, antenna check, RCX STA, LibreLane sign-off, PDN bridges,
KLayout full deck). Renders: [`reports/renders/signoff7/`](../renders/signoff7/).

## Sign-off

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+6.40** | +23.94 | +26.43 |
| hold worst slack (ns) | +1.68 | +0.70 | **+0.28** |

| check | ace_hz_em_signoff7 | ace_hz_irqspis_signoff |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| route DRC, antenna, Magic DRC, KLayout DRC, XOR, power grid | 0 | 0 |
| LVS | "Circuits match uniquely" | same |
| KLayout main deck (660 rules, FEOL + BEOL) | 0 | 0 |
| KLayout density deck | M4.4, M5.4, MT.3 fail (#58) | same |
| KLayout antenna deck (20 rules) | 0 | not run |
| max slew / max cap | 751 / 423 | 875 / 303 |
| disconnected pins | 2 (known) | 2 |
| instances | 67 721 | 68 508 |

ECO routing converged to 0 violations, 0 unrouted, and needed no antenna fix.

**Correction (19 Dec, review).** An earlier version of this table said "KLayout full deck: 0". That run
(`decks=all`) is the main deck only; density and antenna are separate decks, and the open PDK has no latch-up
rules. Run on `final/gds` afterwards:

- **Density** (`rule_decks/density.drc`): Metal4 15.3 %, Metal5 18.3 %, MetalTop 18.3 %, against a 30 % minimum.
  This is the same die-level item as #58, and fill is with the organisers.
- **Antenna** (`rule_decks/antenna.drc`): 0.
- **Latch-up:** the fab rule is not checkable here. Our reading of LU.4 from the design manual
  (`reports/fab_drc_lu4c_17_12_2026/scripts/lu4_manual.drc`, flat, whole die) gives 0 for LU.4a/b/c, but that
  script did not reproduce the fab's markers on the old macro either. The eight SRAMs in `final/gds` are geometry-identical, on every layer, to the
  submodule's macro with the Nwell tap gap fix. Only the organisers' fab deck can confirm LU.4c is gone.

The extra-OCV derate sweep (`hw/pd/checks/run_sta_derate.sh`) runs on `final/`; 5 % is the sign-off
derate:

| derate | max_ss setup | min_ff hold | nom_tt hold |
|---|---|---|---|
| 3 % | +8.46 | +0.37 | +0.84 |
| 5 % | +6.45 | +0.28 | +0.70 |
| 7 % | +4.45 | +0.17 | +0.50 |
| 10 % | +1.44 | −0.001 (2 endpoints) | +0.19 |

## LEC

`hw/pd/lec/run_lec.sh` on `final/nl` against `ace_hz_em_syn` passes, `build/lec_s7.log`:

- **Step 1:** 3387 state elements paired, 72/72 clock gates matched, "equivalent".
- **Step 2, against the RTL:** equivalent. One reference flop is unpaired, `fetch_addr[0]`, and it is proved
  constant 0, as before.

## EM

Model: PDNSim grid with one link per cell pin and per SRAM pin, PRUNE=0. Sources are only the twelve fingers.
Current is unscaled ("scale 1.0"): PSM at ff 125 °C, 3.6 V.

| case | worst | over 1.0× |
|---|---|---|
| ram, equal split | 0.79× (VSS Via2) | 0 |
| stress, equal split | 0.89× (VSS Via2); VDD Via2 0.81×; SRAM Via3 ≤ 0.30× | 0 |
| stress, all SRAM load at one edge (left/right/low/high) | 0.92× (left: an 8-cut VSS Via3) | 0 |
| rail bound | 0.35× / 0.32× (ram), 0.31× / 0.31× (stress) | 0 |

Without the edge straps, the left- and high-edge cases reached **1.22×** on a 6-cut VSS Via3. The straps are
what bring them under 1.0×.

### SRAM activity (Codex review, 19 Dec)

The cases above enable bank 0 (`gen_sram[0..3]`, bottom row) every cycle and leave bank 1 idle. `ram_ss` enables
one bank per access (`ram_addr[10]`), so `em_psm_entry.tcl` now takes `SRAM_BANK=0|1|alt` and a write fraction
`SRAM_WRITE` (unset: the signed-off GWEN activity). Same model as above (`build/em_banks.sh`: routed min SPEF,
PRUNE=0, twelve fingers, macro + pin rewrite, scale 1.0). Static IR is PDNSim's, VDD / VSS.

| case | power | static IR VDD / VSS (mV) | worst EM | worst Metal1 | over 1.0× |
|---|---|---|---|---|---|
| stress, bank 0 (control, = signed off) | 98.09 mW | 16.9 / 18.3 | 0.89× VSS Via2 | 0.20× | 0 |
| stress, bank 1 | 98.09 mW | 18.1 / 20.1 | 0.90× VSS Via2 | 0.22× | 0 |
| stress, banks alternating | 98.09 mW | 17.5 / 19.2 | 0.89× VSS Via2 | 0.21× | 0 |
| stress, bank 0, every access a write | 99.87 mW | 17.0 / 18.5 | 0.90× VSS Via2 | 0.20× | 0 |
| stress, bank 1, every access a write | 99.87 mW | 18.4 / 20.4 | 0.92× VSS Via2 | 0.22× | 0 |
| stress, bank 1, half writes | 98.88 mW | 18.2 / 20.3 | 0.91× VSS Via2 | 0.22× | 0 |
| ram, bank 1 | 87.48 mW | 15.4 / 17.6 | 0.80× VSS Via2 | 0.20× | 0 |

- Bank 1 adds about 2 mV of static IR and up to 0.03× of EM over bank 0. The worst static IR with the SRAMs
  active is 20.4 mV (0.57 %), against the 46-55 mV of the earlier west-edge study on `hzfix`, which predates the
  entry stack, the twelve-finger trim and the edge straps. The rail bound stays at or under 0.33× on every rail.
- **A tool fault found on the way.** The first pass read 1.03× on a VSS Metal1 rail in `ram`, bank 1. The runner
  had named the intermediate netlist `VSS_m.sp`; `em_sp_pin1.py` and `em_sp_macro.py` take the net from the file
  name, so the pin rewrite found no rails and left all 67 283 cell pins as PDNSim's 1 mΩ stars. One `inv_8` pin's
  star bridged 7 µm of the rail at y 556.6 and pulled 0.41 mA through a 0.5 µm segment. Both tools now refuse a
  file name that is not `VDD`/`VSS`. The signed-off figures used the correct names and are unaffected.

## IR drop

**Static.** Use LibreLane's IR step with `LAYERS_RC: null`:

| corner | power | VDD worst / avg (mV) | VSS worst / avg (mV) |
|---|---|---|---|
| nom_tt | 25.3 mW | 5.69 / 4.52 | 6.32 / 5.38 |
| min_ff | 29.7 mW | 6.12 / 4.86 | 6.78 / 5.78 |
| max_ss | 21.8 mW | 5.41 / 4.30 | 6.01 / 5.12 |

That is 0.17-0.20 % of the supply. The stress case (all registers toggling at 0.5, 27 mA) gives about
17 mV, 0.47 %.

**LibreLane's default figure (0.84 mV, `final/metrics.json`) is about 8× too low:**

- `OpenROAD.IRDropReport` sources `set_rc.tcl`, whose `set_layer_rc` overwrites the tech-LEF sheet
  resistance of Metal2-Metal5. Metal4 goes from 0.09 to 4.7e-5 Ω/sq.
- Direct test: the same grid gives 4.90 mV with the tech-LEF values and 0.48 mV after `set_layer_rc`.
- Run the IR step from a copy of the config with `LAYERS_RC: null`.

**Dynamic.** `hw/pd/checks/dyn_ir.py` is a new time-domain solve on the same PDNSim grid, VDD and VSS together,
backward Euler at 0.1 ns over two cycles.

What it models:

- **Current.** Each cell draws its PSM average current only inside its STA switching window:
  - data cells, spread evenly over the window;
  - clock buffers and ICGs, half at each edge;
  - flops, at clock-to-Q;
  - SRAMs, from CLK arrival to the last output.
- **Decoupling:**
  - fill-cap cells, 104 pF (ngspice on `fillcap_4/64`, PDK typical models);
  - half of each net's switched capacitance, 429 pF (SPEF wire cap plus Liberty load-pin cap);
  - N-well junction, 161 pF under standard cells and 127 pF in the SRAMs. This comes from the GDS area and
    perimeter and `diode_nw2ps_06v0` at 3.6 V reverse bias.

Worst cell supply collapse (VDD drop + VSS bounce at the same cell):

| case | peak current (avg) | worst collapse | time above 5 % of V | ∫ collapse/V dt |
|---|---|---|---|---|
| stress, ff windows, 3.6 V | 627 mA (27 mA) | 617 mV, 17 % | 9.2 ns | 1.6 ns |
| ram, ff windows, 3.6 V | 620 mA (24 mA) | 599 mV, 17 % | 9.0 ns | 1.5 ns |
| stress, ss windows, 3.0 V | 201 mA (27 mA) | 262 mV, 8.7 % | 13.6 ns | 1.9 ns |

- **Where.** The worst cells are in the dense logic at the left of the die, (177, 858) µm, and in the top
  right, (1588, 1446) µm, 1.6 mm from the west fingers. In stress the SRAM pin pairs reach at most 532 mV.
- **When.** The droop is a burst at each clock edge (0-10 ns and 50-60 ns). It is below 2 % of the supply for
  more than 80 % of the cycle.

**Setup is not at risk.** Even if every cell on the worst max_ss path sat at the worst-hit node for the whole
cycle, ∫ collapse/V dt = 1.9 ns. At a delay sensitivity of about 1.5× ΔV/V, that adds about 2.8 ns, against
+6.40 ns slack.

**Hold is met under the droop** (`hw/pd/checks/dyn_ir_hold.py`). Every min_ff hold path with under 1 ns of
slack is re-timed against the supply waveform at its own cells: 2004 endpoints, 1789 `clk`, 144 reset removal,
71 `jtag_tck`.

How:

- **Paths.** OpenSTA `report_checks -format json` gives every cell on the launch clock branch, the data path and
  the capture clock branch, with its arrival times. The sign-off 5 % derate is included.
- **Droop per cell.** `dyn_ir.py --probe` records the supply collapse at each of those 7045 cells over the cycle.
  Each cell arc's delay is scaled by `f(3.6 V - worst collapse between its input and output arrival)`.
- **Delay against voltage.** `f` is fitted per cell type, as `V/(V-Vt)^a`, through the ff_n40C libraries at
  1.98, 3.60 and 5.50 V, at a common slew and load. Vt is about 1.08 V and a about 1.23; at 3.0 V cells are
  12-22 % slower than at 3.6 V.
- **Asynchronous clock.** `jtag_tck` paths are evaluated at every phase of the waveform and the worst is kept.

- **Capture requirement.** The capture flop's own hold (or removal) time is re-read from its tables at the
  path's data and clock slews and at the flop's supply within 1 ns of the capture edge. The tables at the three
  voltages come from `hw/pd/checks/dyn_ir_fit.py`, which also writes the delay fits; the hold time is
  interpolated quadratically in V. Any increase over the 3.6 V value comes off the slack.
- **SRAM pins.** 48 of the endpoints are SRAM `CEN`/`WEN`/`D` pins. The macro has one library per corner, so
  there are no tables at other supplies, and the probe does not cover the macro. For these the checker
  assumes the worst SRAM pin-pair collapse of the stress case (532 mV, times the droop scale) and scales
  the hold requirement like a median standard cell. That is a proxy, not characterisation.

| droop | worst hold slack | violators | worst SRAM-pin endpoint (proxy) | largest capture hold increase |
|---|---|---|---|---|
| none (sign-off) | +0.282 ns | 0 | +0.299 ns | - |
| ram activity | +0.203 ns | 0 | +0.203 ns (`gen_sram[5]` CEN) | 159 ps |
| stress activity | +0.228 ns | 0 | +0.228 ns | 159 ps |
| ram × 2 | +0.013 ns | 0 | +0.013 ns | 434 ps |
| stress × 2 | +0.084 ns | 0 | +0.084 ns | 434 ps |
| ram × 3 | −0.466 ns | 3 | −0.466 ns | 1033 ps |
| stress × 3 | −0.299 ns | 3 | −0.299 ns | 1033 ps |

Without the SRAM pins the standard-cell paths keep +0.27 ns at ×1 and +0.25 ns at ×3; the largest
standard-cell hold-time increase is 57-87 ps at ×1 (reset removal on `u_cpu_ss._604_/RN`).

**What this changes.** The margin is now set by the SRAM enables, not the flops. At the measured droop it is
+0.20 ns. At twice the measured droop it is nearly gone, and at three times it fails, though the ×3 case
puts 1.6 V of collapse on a 3.6 V macro for the whole hold window. The re-harden should add hold margin on
the SRAM `CEN`/`WEN` paths, and the SRAM figures should be replaced by characterised numbers if the macro
authors can provide a reduced-supply library.

**Why so little on flop paths.** The droop slows the launch and capture clock branches almost equally. On the
worst flop path (`u_qspi._2623_/D`, stress) the capture clock arrives 96 ps later, but the launch clock and
data together are 83 ps later, and the flop's hold time barely moves, so the net cost is 13 ps.

**Not modelled:**

- wire delay, which is unchanged;
- the SRAMs' internal timing, and their hold requirement at reduced supply beyond the proxy above.

**Limits:**

- **Missing capacitance makes it pessimistic.** Cell-internal node capacitance and the SRAMs' own internal
  decoupling are left out.
- **Ideal sources make it optimistic.** The fingers are ideal, with no package, bond-wire or padring inductance.
- The current shapes are window-spread, not per-transition.

## Review of the exported files (19 Dec)

Checks made directly on `final/`, after the export:

| check | result |
|---|---|
| Pins against the organisers' `A12_ACE.def` (`scripts/pin_compare.py`) | all 238 signal pins identical in layer, box and direction; supply on the twelve Metal2 fingers |
| GDS | one top cell, 1620 × 1620 µm; `final/gds` is byte-identical to the GDS that was signed off and to `origin/dev` |
| SRAM macros in the GDS | geometry-identical on every layer to the submodule macro (Nwell tap gap fix) |
| Supply short, metal only, SRAM internals included (`scripts/supply_short.py`) | VDD and VSS are separate nets; the six fingers of each are one net |
| Mask ROM (`sw/scripts/check_mask_rom.sh`) | matches |
| Pad-control constants in `final/nl` (clk, reset, UART, JTAG pulls and enables) | 18 of 18 as in `grouper_soc_chip_core.sv` |
| STA with every clock propagated | 0 setup and 0 hold violations in all three corners |
| Slow-slew pins on critical paths, max_ss | none on any path with under 12.5 ns of slack |

Findings:

- **The sign-off SDC propagates only `clk`.** `jtag_tck` and the generated `qspi_sck` are created after
  `set_propagated_clock [all_clocks]`, so sign-off STA treats them as ideal. With all clocks propagated the
  layout still passes: `jtag_tck` hold is +0.39 ns at min_ff (+0.45 ideal), and the QSPI SIO inputs have
  +36 ns setup at max_ss and +4.9 ns hold at min_ff. Move the `set_propagated_clock` line to the end of
  `grouper_chip_core.sdc` before the next harden.
- **Clock buffers over the capacitance limit.** 90 of the 423 max-cap violators are clock-tree pins. The worst
  is `clkbuf_leaf_13` at 1.09 pF against the 0.2 pF limit. Clock slew at max_ss is over 1 ns on 17 clock pins
  and reaches 2.99 ns at three SRAM `CLK` pins. That is inside the SRAM library's characterised range (7.09 ns)
  and inside the 3 ns limit, but only just. At min_ff the worst is 0.87 ns.
- **36 data pins have slew beyond the standard-cell tables (5.2 ns) at max_ss.** The worst is 7.2 ns, in the
  interrupt priority logic. Their delays are extrapolated. None is on a path with under 12.5 ns of slack.
- **Hold margin.** The +0.28 ns at min_ff is after 0.25 ns of clock uncertainty and the 5 % derate.

## Gate-level simulation on `final/nl`

Results so far (zero delay, `run_chip_core_gl.py`):

- **JTAG:** 3/3 pass, random flop init.
- **Boot:** pad controls, boot greeting and RAM round-trip pass. RAM banks was still running at the time of
  writing.
- **Still running:** the firmware images (`fw1`-`fw4`) and max_ss SDF. `bus_fault` and `gpio_sync` are
  expected not to run at gate level: their tests look up RTL signals.
