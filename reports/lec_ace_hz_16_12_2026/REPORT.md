# Logic equivalence: hardened `grouper_soc_chip_core` vs RTL (2026-12-16)

`main` @ `aa06178`.
Netlist under test: `final/nl/grouper_soc_chip_core.nl.v` (hzfix signoff, after PnR, CTS, repair and the hand ECOs).

## Result

| Step | Compared | Result |
|---|---|---|
| 1 | `final/nl` vs a fresh LibreLane synthesis of `main` | **equivalent** (ABC `cec`, 4.8 s) |
| 2 | that synthesis vs an independent Yosys reference of the RTL | **equivalent** (ABC `cec`, 8.5 s) |

Together: the netlist going to the fab implements the RTL on `main`, as the slang frontend reads it.

Reproduce (about 2 minutes on a laptop; rerun 2026-12-16 after the review fixes, still `LEC PASS`):

```bash
cd librelane/classic && SYNTH_ONLY=1 LL=librelane-3.1 ./pnr_slim.sh config_ace_hz.yaml eqsyn && cd ../..
hw/pd/lec/run_lec.sh          # prints LEC PASS / LEC FAIL; scratch goes to build/lec
```

It needs Yosys with the yosys-slang plugin (`YOSYS`, `SLANG_PLUGIN`), `yosys-abc` and the PDK liberty (`PDK_ROOT`).
Scripts are in `hw/pd/lec/`: `build_lec.py` (step 1 cut), `build_lec_rtl.py` (step 2 cut, clock-gate folding),
`sig_pair.py` (signature pairing), `diff_sim.py` (lists differing outputs when a check fails), and
`manual_pairs_ace_hz.txt` (the 14 pairs by Q name, with reasons).

## Method

Both steps are combinational checks. Each netlist is cut at its state elements (flops, clock gates, the eight SRAM macros). Every state element's outputs become shared inputs, and its inputs (D, CLK, RN/SETN, and the macro pins) become compared outputs. Both sides are flattened over the liberty cell functions (`tt_025C_3v30`) and compared with ABC `cec`.

- **Pairing, step 1.** All 3,006 state elements are paired, and every pair has the same cell type, so reset polarity and value match.
  - 2,940 flops and macros pair by Q net or instance name, looking through PnR's output and max-cap buffers.
    `build_lec.py` can also pair leftovers by order within a module and cell type; for this netlist none needed it.
    (An earlier version of its summary line counted clock gates as "by order", printing 2,964 / 42.)
  - The 66 clock gates pair by the exact set of flops each one clocks, traced through the CTS buffers.
  - The CLK pins are compared too, so every flop is confirmed to be clocked by the corresponding gate.
- **Pairing, step 2.**
  - LibreLane's 65 inserted clock gates are folded back into enables: `D' = (E | TE) ? D : Q`.
  - Flops pair by Q net and alias groups. Leftovers pair by random-simulation signatures of their D functions (iterated), and the last 14 by reading the RTL (`hw/pd/lec/manual_pairs_ace_hz.txt`).
  - A wrong pairing can only make the check fail, never pass: if every paired next-state function and every output
    match under the mapping, the two machines are equivalent from matching reset states, however the pairs were found.
- **One flop removed by synthesis.** Hazard3 `frontend.fetch_addr[0]` is kept by the reference and removed by LibreLane (`opt_dff -sat`).
  - Proved here with Yosys `sat`: it resets to 0, and its next state is 0 whenever it is 0, so it is 0 in every reachable state.
  - It is then tied to 0 in the reference. `run_lec.sh` does this for any leftover zero-reset flop, and only if the proof succeeds.
- **The check has teeth.** Injected faults (by hand, on the cut netlists) are all reported as not equivalent:
  - a NAND→NOR swap in the CPU (both steps);
  - two UART flops' D inputs crossed (both steps);
  - one folded clock-gate enable dropped (step 2).

## What this does not cover

- **The frontend.** Both RTL readings go through yosys-slang. A slang misreading of the RTL would be in both netlists. RTL simulation, riscv-formal on Hazard3 and the gate-level sims cover this from the other side.
- **Clock-gate timing semantics.** Folding assumes `icgtp` latches its enable while CLK is low, i.e. it behaves as a clock enable sampled at the edge. That's the cell's function; its timing is STA's job.
- **SRAM macros and the root `u_icg` are black boxes.** Their pin connections are compared, not their contents.
- **Nothing analogue or timing-related.** This checks logic only, not timing, slew, power or DRC.

## Observation: static function in `hazard3_csr.v`

`update_nonconst` (`hazard3_csr.v:151`) is a Verilog-2001 function without `automatic`, called from two clocked always blocks (`mtvec`, `mie`). Slang models its arguments as static storage with two drivers. Both Yosys runs warn about 64 conflicting-driver bits, LibreLane's included.

Those nets have no readers and are removed by `opt_clean`, so no gate in any netlist depends on them. The `mtvec`/`mie` logic comes from the inlined function body, and step 2 shows the synthesis matches it. The gate-level firmware tests exercise this path: start-up writes `mtvec`, and `uart_irq` uses `mie`.

## Pitfall found on the way

`write_blif -impltf` leaves `$true`/`$false` undefined, and ABC then ties undefined nets to 0, which silently turns every constant 1 into 0. The first version of step 1 used it. The final runs write constants explicitly, and both steps were rerun.
