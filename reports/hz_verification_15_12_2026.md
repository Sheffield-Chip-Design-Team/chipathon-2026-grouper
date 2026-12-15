# Grouper on Hazard3 (`hz/ace-8k`): verification and sign-off report

Date: 2026-12-15. Branch `work/hz-formal`, on top of `hz/ace-8k` at `033a309`. No RTL was changed for any
of this; anything wrong in the RTL is filed as an issue for the design team to decide on.

## 1. Summary

| Area | Result |
|---|---|
| Block and SoC formal (SymbiYosys) | 11 tasks pass; 4 tasks fail on two real RTL findings (H-1, H-2) |
| Mutation checks on the formal harnesses | 5 / 5 mutants caught |
| riscv-formal on Hazard3, Grouper configuration | 79 + 1 + 1 checks pass; the only failure is the superseded interrupt-storm liveness check |
| Physical sign-off, `ace_hz_eco_final` | setup and hold met in all three corners; LVS, Magic/KLayout DRC, antenna and XOR all clean |
| Gate-level simulation of the signed-off netlist | 4 tests × 3 flop-init modes, see section 5 |
| Still blocking submission | the 30-pad pin DEF from the organisers; the team has to decide on the slew/cap limits |

## 2. Formal: blocks and SoC (`hw/formal/`, `make formal`, `make formal-all`)

The AHB-Lite checker `ahb_lite_pc.sv` is written from the public AMBA spec, IHI 0033C. It is applied to every bus port.

| Task | Mode | Result |
|---|---|---|
| `gpio … soc`, `gpio … generic` | unbounded proof | PASS (#33 fix confirmed) |
| `interconnect … ship`, `debug` | unbounded proof | PASS (#32 fix confirmed) |
| `interconnect … ship_mapped`, `debug_mapped` | unbounded proof | PASS (run 2026-12-15, now in `make formal`) |
| `interconnect … ports_bmc` | BMC 20 | PASS |
| `cpu … no_reset` | BMC 20 | PASS |
| `cpu … cover` | cover 16 | PASS, every cover reached |
| `soc … soc_waived` (whole `periph_ss`) | BMC 80 (40 clocks) | PASS |
| `soc … cover` | cover 40 | PASS |
| `cpu … no_dm_reset`, `cpu … full` | BMC 20 | **FAIL: H-1** |
| `soc … soc`, `soc … bmc` | BMC 40 | **FAIL: H-2** |

Each mutant is one deliberate bug planted in a copy of the RTL, and the harness must catch it. All five were caught:

- GPIO treating BUSY as a transfer
- GPIO treating IDLE as a transfer
- the RAM collide wait removed
- the bank switch decoded too wide
- peripheral HTRANS not gated

Limits:

- `cpu_ss` and `periph_ss` are bounded checks, not proofs.
- `cpu … no_reset` needs reference-model invariants before it can close by induction.

## 3. Formal: riscv-formal on Hazard3 (`make formal-isa`)

This uses Hazard3's own riscv-formal setup, with the wrapper re-parameterised to what `cpu_ss` builds:

- RV32EMC with `MUL_FAST=0` and `MULDIV_UNROLL=1`;
- Xh3irq with 2 IRQs;
- the debug module with 2 triggers.

| Config | Checks | Result |
|---|---|---|
| `checks.cfg` | 70 instruction checks | 70 PASS |
| `checks.cfg` | reg, pc_fwd, pc_bwd, unique, causal, bus_imem/dmem (+ fault) | 9 PASS |
| `checks.cfg` | liveness with free interrupts | FAIL, expected: a divide restarts on every interrupt entry. Superseded by `checks_live` |
| `checks_etrap.cfg` | an instruction naming x16-x31 must trap (RV32E) | PASS |
| `checks_live.cfg` | liveness, interrupts held low | PASS |

The suite took about 10 h at `JOBS=5`. The slowest checks were `insn_div` (5 h 05 m), `insn_mulhsu` (4 h 43 m) and `insn_rem` (4 h 03 m).

Assumptions:

- Retired instructions name only x0-x15. The etrap check asserts the trap separately.
- The debug request inputs are idle, and the trigger CSRs are untouched.

## 4. Physical sign-off (`reports/ace_hz_eco_15_12_2026/NOTES.md`)

The run is `librelane/classic/runs/ace_hz_eco_final` (local, not committed): the 1620 × 1620 µm ACE slot at 10 MHz, signed off at 3.3 V.

| Check | Base `ace_hz` | Signed off |
|---|---|---|
| Setup WNS, max_ss / nom_tt / min_ff | −2.91 (24 paths) / +26.4 / +27.8 ns | **+0.26** / +26.1 / +27.6 ns |
| Hold WNS, max_ss / nom_tt / min_ff | +1.63 / +0.64 / +0.24 ns | +1.58 / +0.72 / +0.30 ns |
| Route / Magic / KLayout DRC | 0 / 0 / 0 | 0 / 0 / 0 |
| KLayout DRC on the bridged GDS | not run | 0 |
| LVS | 0 | 0 errors, 0 unmatched |
| Antenna nets / pins, XOR | 0 / 0, 0 | 0 / 0, 0 (re-measured) |
| Max slew, max_ss / nom_tt / min_ff | 38 / 14 / 0 | 13 / 0 / 0 |
| Max cap, max_ss / nom_tt / min_ff | 121 / 76 / 63 | 153 / 85 / 62 |
| IR drop, std cells | – | 0.52 mV, 38,221 cells (69 %) |

Slew and cap are counted against LibreLane's PDK defaults of 3 ns and 0.2 pF, not against the library's own limits:

- the worst slew is 3.8 ns, against the `ss` library's 15.6 ns limit;
- every cap violator is within its driver's library `max_capacitance`.

The recipe is the team's timing and antenna ECOs with Metal2 keep-outs, followed by a local RCX-driven slew ECO and a Metal4 reroute of `net1565`. The local scripts are in `reports/ace_hz_eco_15_12_2026/scripts/`.

## 5. Gate-level simulation (signed-off netlist)

The test is `hw/tb/top/run_chip_core_gl.py` run on `ace_hz_eco_final/final/nl`. It is zero-delay and functional (no SDF).

| Flop init | reset_pad_controls | boot_greeting | ram_roundtrip | ram_banks |
|---|---|---|---|---|
| 0 | PASS | PASS | PASS | PASS |
| 1 | PASS | PASS | PASS | PASS |
| random (seed 1) | PASS | PASS | PASS | running when this was committed |

No SDF-annotated run has been done yet.

## 6. Adversarial review (2026-12-15)

Problems in this work, now fixed:

- The README claimed `ship_mapped` / `debug_mapped` pass, but they were not in `make formal` and had not
  been run. They have now been run and pass, and they are in `FORMAL_TASKS`.
- The README had a duplicate etrap bullet. It has been removed.
- `NOTES.md` pointed at local scripts under git-ignored `build/`. The scripts are now copied into the report
  directory and made repo-relative.
- The first ECO sign-off reported antenna 0 because resuming from RCX carries metrics forward. It actually
  had 23 violations. The final sign-off resumes from `CheckAntennas-1`, so every number above was
  re-measured.

Checked and confirmed:

- **H-2** is reproducible in simulation as well as in formal.
- **H-1** follows directly from `cpu_ss.sv`: `dph_ext` and `read_wait` sit on `rst_n_cpu`, and `c_hready` comes from them.
- The two upstream commits after `527ebd9` touch neither the RTL nor these files.
  - `7caa8d8` fixes the filler-power LVS problem in the team's ECO scripts the same way the local fix does.

Observation, not filed: `033a309` works around garbled UART characters right after the bank switch.

- The firmware's `init_uart()` changes the baud rate while the testbench switches its own baud separately.
- So this looks like testbench timing rather than RTL, but nobody has shown it either way.
- One way to settle it is a GLS or RTL run with the testbench's baud switch delayed until the bootloader's last stop bit.

## 7. Issues filed for the design team

Each issue gives the evidence and two or three possible fixes; the choice is the design team's.

| Issue | Topic |
|---|---|
| #44 | H-1: `cpu_ss` CPU-only reset orphans an in-flight peripheral transfer |
| #45 | H-2: `ahb_spi_m` TX store to a full FIFO is held, stalls IDLE |
| #46 | `config_ace_hz*` missing the VSS Metal2 strap obstruction |
| #47 | `eco/signoff_eco.sh` resuming from RCX skips antenna / route-DRC re-measurement |
| #48 | 30-pad organisers' DEF needed to replace the placeholder pin template |
| #49 | Decision on max slew / max cap limits |
| #50 | Stale `sw/boot/boot.hex` / `boot.vmem` |
| #51 | `LIB` paths hard-code `/foss/pdks` |
| #52 | Stale `AHB_SPI_S_BASE` in `sw/src/config.h` |
| #53 | `rom_ss` out-of-range ROM index |

## 8. Not done

- No SDF (timed) gate-level simulation.
- No FuseSoC RTL regression was run as part of this report.
- `cpu_ss` / `periph_ss` formal is bounded.
- The pin template is a placeholder, so the layout is not submittable until the organisers' DEF is in.
