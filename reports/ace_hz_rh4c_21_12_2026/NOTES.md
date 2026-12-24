# ace_hz_rh4c: re-harden for slew and capacitance, RTL unchanged (21 Dec 2026)

`final/` holds `ace_hz_rh4c`, on `work/qspi-tapeout` from 21 December and on `dev` and `main` from 22 December
(PRs #80 and #81). It replaces `ace_hz_em_signoff7`
([`NOTES.md`](../ace_hz_em_signoff7_19_12_2026/NOTES.md)).

- **What stayed the same:** the RTL (`hw/rtl`, `sw/boot`), the boot ROM image, the power network and the SRAM
  placement. The DEF's VDD/VSS special nets are identical to signoff7's: the twelve west fingers, the under-ring
  stack, the bridges and the six SRAM edge straps.
- **What changed:** the standard-cell placement, the clock tree and the signal routing. The goal was fewer max-slew
  and max-cap violations.

GDS SHA-256 `069117687c490474b83a54a7b1a128f5fa02cc72cf2d54ca7a45a09acdd9ce2c`.

## How it was built

**Tools:** LibreLane 3.1.0rc2, OpenROAD fork lln-26.4.post5 and open_pdks gf180mcuD 354ca965. The config is
`librelane/classic/config_ace_hz_rh4.yaml`.

**Flow:**

1. **Full flow** (`ace_hz_rh4`), with the clock-tree patch
   (`librelane/classic/scripts/patch_cts_macro_buf.py`). The patch puts each SRAM `CLK` on a `clkbuf_20` and
   resizes clock buffers by their measured load. It checks its own result, and `pnr_slim.sh` stops the flow
   without that check line.
2. **ECO chain:**
   - drive and risk fixes over three rounds;
   - an antenna pass;
   - the signoff7 SRAM edge-strap and PDN ECO (`sramb1`, sign-off `ace_hz_rh4b`);
   - eight hold and drive cells (`h1`: `h1_buf_0..7`);
   - sign-off `ace_hz_rh4c`.

The scripts are in [`scripts/`](scripts/README.md). Every stage there has a row in the README's table.

**Reproducibility:**

- A full rerun of stage 1 (`ace_hz_rh5`) gave a netlist and DEF byte-identical to `ace_hz_rh4`.
- A rerun of stage 6 from the committed scripts matched the original `h1` component for component, with the same
  STA at every corner.

## Sign-off

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+6.82** | +25.00 | +26.99 |
| hold worst slack (ns) | +1.76 | +0.75 | **+0.33** |

| check | ace_hz_rh4c | ace_hz_em_signoff7 |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| route DRC, antenna, Magic DRC, KLayout DRC, XOR, power grid | 0 | 0 |
| LVS | "Circuits match uniquely" | same |
| KLayout full deck | 7: DCF.1a ×4, M4.4, M5.4, MT.3 (fill density) | M4.4, M5.4, MT.3 (#58) |
| max slew / max cap, max_ss (limits 3 ns, 0.2 pF) | **88 / 231** | 751 / 423 |
| over the library's own limits | 0 / 0 (worst slew 3.95 of 15.6 ns; worst cap ratio 0.19) | not checked |
| instances, utilisation | 69,228, 85.7 % | |

**Remaining slew and cap entries:**

- **Slew:** worst 3.95 ns.
- **Cap:** the largest is 0.746 pF, on a `clkbuf_20` driving SRAM clock pins. Each pin is 0.313 pF.
- **Limit:** the 0.2 pF limit is kept, and the SDC is unchanged.

**Fill density:** the DCF.1a, M4.4, M5.4 and MT.3 items are density rules for the organisers' die-level fill, the
same class as #58.

## Checks on the layout

The runners are in [`scripts/checks/`](scripts/README.md#checks-on-the-result-checks). Each was rerun from the
repository copy, and the results below are from those runs.

**Logic and timing:**

- **LEC:** PASS. `hw/pd/lec/run_lec.sh` was run on `final/nl` against the synth-only run `ace_hz_rh4_syn`, with
  3,313 of 3,313 flops paired and 4 constant flops proved.
- **Extra derate (10 %):** +1.75 / +0.089 / +0.345 ns, 0 violators.
- **CDC:**
  - Every flop's clock and reset trace to their roots.
  - All 33 `clk`→`jtag_tck` and 40 `jtag_tck`→`clk` capture flops are gated by the synchronised handshake.
- **Further timing review:**
  - No min-pulse-width or min-period violators.
  - Recovery +67.6 ns, removal +0.43 ns.
  - Worst SRAM pin setup +19.4 ns.
  - At min_ff, one hold endpoint is under +0.35 ns (the +0.326 ns sign-off worst) and 20 are under +0.40 ns.

**Gate-level simulation (Icarus, `final/nl`):**

- **Boot:** 12/12, with flops starting at 0, 1 and random.
- **JTAG:** 3/3.
- **SDF boots at max_ss and min_ff** (flops random): 4/4 each.
- **Firmware images:** 19 of 21 pass, each checked to be the right image.
  - Pass: `hello_world`, `uart_echo`, `uart_irq`, `gpio_regs`, `fibonnaci`, `stdlib_fmt_conv`,
    `stdlib_fmt_width`, `rom_oob`, `stdlib_mem`, `stdlib_str`, `stdlib_strtoul`, `qspi`, `qspi_mem`, `qspi_xip`,
    `spi_m`, `reset_inflight`, `gpio_echo`, `irq_sources`, `spi_s_loop`.
  - `bus_fault` and `gpio_sync` look up RTL hierarchy and cannot run on a netlist.

**CVC with full SDF** (`hw/pd/gl/cvc/run_cvc.sh` on `final/`):

- The zero-delay run and both timed corners are clean, with only the allowlisted SDF diagnostics.
  `hw/pd/gl/cvc/sdf_allowlist.txt` now lists rh4c's: one `xnor2_1`, `u_qspi._2156_`, with two IOPATH entries
  per input.
- The 20 ns-clock control fails (882 violations).
- A cut-off SDF is rejected by `check_sdf_complete.py`.

**Boot ROM:**

- `check_mask_rom.sh`: `sw/boot` is the layout image.
- `check_boot_rom.sh`: the source still rebuilds to the recorded reference.

**Power:**

- **Static IR:** 0.17-0.18 % in every corner, using the tech-LEF sheet resistance.
- **EM:** all 14 SRAM load cases, including the edge-loaded ones, are 0 over 1.0×.
- **Supply droop:** `hw/pd/checks/dyn_ir_hold.py` gives a lower bound on hold slack under the time-domain droop.

  | case | 1× | 2× |
  |---|---|---|
  | bank 0, RAM | +0.311 ns | +0.292 ns |
  | bank 0, stress | +0.311 ns | +0.289 ns |
  | bank 1, stress with writes | +0.302 ns | +0.221 ns |

  - Every case passes, and every hold path is covered.
  - At 3× droop the cell supply leaves the characterised range (below 1.98 V), so the bound holds to 2× only.

## Open items

- **Slew and cap:** 88 and 231 entries over the project limits, as above. All are within the library limits.
- **Fab DRC:** not run on rh4c. The fab found no errors on v8-10, which holds signoff7 (24 December): its fill density
  (#58) and the SRAM Nwell tap fix (LU.4c, #59) are both clean there.
- **Organisers' audit (done, 22 December):** `validate-info` and `chipathon-audit --strict` pass on `main` with 0 errors,
  and their tool generates our pin template exactly (`scripts/checks/organisers_audit.sh`, tool at `2f41a0a`; result in
  [`organisers_check_22_12/`](organisers_check_22_12/audit.csv)). Their full-chip DRC and LVS have not run on rh4c.
  - The DEF's 238 signal pins match `A12_ACE.def` exactly, and the supply pins are the same twelve fingers as
    signoff7's.
  - In the LEF, `gpio_10_PDRV0` and `gpio_13_PD` are now 1.0 µm long, as in the template. signoff7's LEF showed
    1.46 µm for them.
- **Organisers' pull:** the last A12 they integrated that we have seen (v8-10) is `ace_hz_em_signoff7`. On 24 December we
  asked them to pull rh4c (release 1.3.0) and rerun the fab DRC, with signoff7 as the fallback (internal deadline
  27 December).
- **Fit in the die (24 December):** against v8-10, all 250 chip-level Metal2 shapes that meet A12's edge also meet rh4c,
  and there is no Metal2-Metal5 spacing below the rule across the edge, fill excluded.
