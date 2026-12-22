# signoff7 review follow-up (19 Dec 2026)

What was done about each item of the adversarial review of `ace_hz_em_signoff7`. The layout in `final/` is
unchanged (GDS SHA-256 `1861aff2cf1d923eaf814698584de203f63d70db7a2bc9b3e793a12ae0741902`, local tag
`tapeout/ace_hz_em_signoff7` on `61c4701`).

## Timing constraints

| Item | Result |
|---|---|
| `jtag_tck` and `qspi_sck` ideal at sign-off | `grouper_chip_core.sdc` now propagates every clock after the last `create_clock`. RCX STA on `final/odb` with every clock propagated: max_ss setup **+6.46 ns**, hold +1.68; nom_tt +23.94 / +0.70; min_ff +26.42 / **+0.28**. Same as sign-off: nothing was hidden. |
| Derate in the SDC | `TIME_DERATING_CONSTRAINT / 100` was Tcl integer division: with the setting given as `5` (not `5.0`) the derate silently became 0 and setup read +11.47 ns. LibreLane passes `5.0`, so sign-off was right; the SDC now divides by `100.0`. |
| QSPI SIO input delays (2–30 ns) | Derived from the `gf180mcu_fd_io__bi_t` liberty: max 13.8 (pad out, ss, 20 pF) + 1 + 7 (PSRAM tACLK) + 1 + 4.0 (pad in, ss) = 26.8 ns, under 30; min 2.3 + 1 + 0.9 = 4.2 ns, over 2. The values stand; the SDC comment gives the arithmetic. |

## Electrical rule violations (max_ss)

RCX STA counts 634 slew pins and 424 cap nets (LibreLane's report gave 751 / 423 across its own corners).
Every violation is against the design guard (3 ns, 0.2 pF), not the library: no driver exceeds its liberty
`max_capacitance` and no pin exceeds the library's 15.6 ns `max_transition`. Clock pins: worst 2.99 ns at the
CLK of SRAM 2, 5 and 6, under the macro's 7.09 ns limit.

An in-place ECO was tried (`librelane/classic/eco/drv_gap_eco.tcl`, `drv_gap_list.tcl`; three passes):

| pass | change | route DRC | max_ss slew pins | setup / hold (max_ss) |
|---|---|---|---|---|
| a1 | 2 resizes, 92 repeaters | 23 | 454 | +6.42 / +1.68 |
| a2 | without the 13 repeaters near those violations | 7 | 462 | +6.46 / +1.67 |
| a3 | without 5 more | 9 | 460 | +6.45 / +1.67 |

The die is at 87% placement utilisation and DPL cannot legalise around new cells (21k moves, DPL-0033), so the
repeaters go only where a gap already exists, and the router does not converge. None of the three is a candidate.
A clean fix means re-hardening with a lower `MAX_TRANSITION_CONSTRAINT`/max cap and repeating every sign-off check.
That is not started: it replaces the layout.

## Clock-domain crossing

`hw/formal/cdc/apb_bridge_cdc.sby`: an unbounded proof (abc pdr, ~2 min) of `hazard3_apb_async_bridge`, the
DMI data crossing between `jtag_tck` and `clk`, with unrelated clocks and synchronisers that may resolve late. All covers reached
(two back-to-back transfers, an error response); two handshake mutants caught. The structural check
(`hw/pd/checks/cdc.py`) on signoff7: 41 jtag→clk and 34 clk→jtag arcs, all handshake-qualified.
The second crossing, `dmihardreset_req` (a `jtag_tck` flop that resets the `clk` side of the bridge alone), is
now in the same harness (tasks `hr_*`): the reset may come at any time, as long as the RTL allows, under three
SoC facts (`jtag_tck` no faster than `clk`, at least 15 `jtag_tck` cycles between DMI accesses, a debug module
that never stalls). The proof is unbounded (abc pdr, 28 min) and every cover is reached. A reset in mid-transfer can repeat the interrupted DMI access and return a stale
response; the spec allows that, but a repeated SBA or abstract-command write has side effects
(`docs/system/known-issues.md`).
OpenCDC and Tachyon CVC are not installed (see below).

## Coverage and formal

| Item | Result |
|---|---|
| `ram_ss` branch/expr 65% | The misses were in the vendor SRAM model (X-on-address branch). `vendor_cov.vlt` excludes it; `ram_ss.sv` is at 100% line, branch and toggle, and the floors are now 100. |
| QSPI single legs 54–69% line | By design: each targets one part. Merged over all five legs: line 82.9%, branch 85.9%, expr 91.4%, toggle 58.8% (the aperture leg adds the whole fabric's toggles). The block-wide `ahb_qspi_directed` leg alone: 92.1 / 92.5 / 96.9 / 92.4. |
| UART had no formal | `hw/formal/uart/ahb_uart.sby`: AHB-Lite subordinate rules, error responses, CTRL register, and the FIFOs against an independent model (flags, the byte loaded into the TX shift register, RXDATA reads, overrun), proven for both managers; covers include a byte received over `uart_rx` and one shifted out; eight mutants caught (one only at induction), one equivalent. It found a TX flush in the start bit sending `0x00` (`docs/system/known-issues.md`). |

## Reproducibility

- The ECO chain that produced signoff7 is in `scripts/chain/` (copied from the git-ignored `build/pnr_em/`).
  The scripts carry absolute paths of the machine they ran on.
- Local tag `tapeout/ace_hz_em_signoff7` (not pushed).
- `ip/gf180mcu_ocd_ip_sram` is pinned to `d112027`, which exists only on the fork branch
  `TimothyJNewman/gf180mcu_ocd_ip_sram:fix/nwell-tap-gap-upstream`. If that branch is deleted the tree cannot be
  rebuilt; tag it in the fork, or mirror the commit.

## Second simulator: OSS CVC (Tachyon), full SDF

`hw/pd/gl/cvc/run_cvc.sh` runs the boot test (`tb_boot_cvc.v`, plain Verilog: cocotb has no CVC support) on
`final/nl` under OSS CVC 7.00c (Docker image `pqc-cvc:7.00c`, built from `~/Documents/EDAs/tools/cvc/Dockerfile`).
Unlike the Icarus runs, CVC keeps the SDF's wire (INTERCONNECT) delays and the SRAM's per-bit CLK→Q arcs.

| run | result | timing-check violations | SDF entries not applied |
|---|---|---|---|
| zero delay | PASS, "hi" at 1026.742 µs | 0 | – |
| max_ss SDF | PASS, 1026.855 µs | 0 | 34 |
| min_ff SDF | PASS, 1026.846 µs | 0 | 34 |
| negative control: max_ss, 20 ns clock | FAIL (no greeting), as required | 502 | 34 |

The 34 entries not applied: 32 SRAM `SETUP` checks and 2 `mux2_2` S→Z arcs. The SRAM model's own setup/hold
checks apply instead; their limits are min:typ:max specparams, and CVC takes typ unless told otherwise, so the
slow-corner run uses `+maxdelays` (e.g. address setup 2.21 ns, not 1.28) and the fast-corner run `+mindelays`.
The first runs used typ; the corrected runs give the same result. Three things needed working around, all in build copies:
- CVC stops reading an SDF at the first bus-bit pin on an escaped instance name (`...u_sram_macro.A[9]`, line
  9427 of 488k); a first run that "passed" had annotated only that far. `prep_sdf_netlist.py` renames `.`, `[`, `]`
  inside escaped names in the netlist and SDF.
- The SRAM model uses its specparam `Tdly` outside the specify block (Icarus accepts, CVC does not); the copy uses 100.
- Compiled mode fails to link with wire delays (CVC bug); the SDF runs use `+interp` (about 3 min each).

Scope: boot to the ROM greeting only, which runs the CPU from ROM, its RAM stack and the UART. The firmware and
JTAG tests remain Icarus-only.

## Not done here

- OpenCDC is not installed.
- Re-harden for slew/cap (above).
