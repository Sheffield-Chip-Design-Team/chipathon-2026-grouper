# ace_hz_qspi3: sign-off with the SPI master HREADYOUT fix (17 Dec 2026)

Supersedes `ace_hz_qspi2_signoff` (`reports/ace_hz_qspi2_17_12_2026/`), whose
RTL still had the SPI master's combinational `HWDATA` -> `HREADYOUT` path.

Inputs: `work/qspi-tapeout` at `4126026` (SPI master fix `bfa680e`, config
commits `fff4b3d`, `05d3627`, `1080579`, `4126026`), `config_ace_hz.yaml`,
LibreLane 3.1.0rc1 and OpenROAD 26Q4 from `~/Documents/EDAs`, run locally with
the kit in `build/pnr_qspi3/` (copy of `build/pnr_qspi2/`, tag renamed).

## Getting a base that routes

| try | config | result |
|---|---|---|
| 1 | density 62, CTS 12 sinks / 40 um, `CTS_MAX_CAP 0.2` | CTS added 114 clock buffers (771 vs 657); post-GRT repair failed legalisation, DPL-0033 at 86.5 % |
| 2 | density 65, CTS back to 20 / 60 um | DPL-0033, 7 overlaps at 86.2 % |
| 3 | density 68 (qspi2 settings) | same placement as try 2, same 7 overlaps |
| 4 | density 68, `GRT_DESIGN_REPAIR_MAX_{SLEW,CAP}_PCT` 30 -> 25 | routed, full flow exit 0 |

- **Density has no effect on this die.** Global placement raises 62, 65 and 68
  alike to a uniform 0.72 (GPL-0302, "too low for the available free area");
  HPWL is identical to the digit in tries 1-3. The config is back at 68.
- The SPI-fix netlist lands just past what post-GRT repair at a 30 % margin can
  legalise (369 buffers fitted on qspi2 at 86.1 %; 355 did not at 86.2 %). At
  25 % repair finds 329 slew / 184 cap nets instead of 756 / 421 and inserts 110
  buffers. `scripts/margin_sweep.sh` steps 25 -> 22 -> 20 and stops at the first
  that routes; 25 did.

Base `ace_hz_qspi3`: route DRC 0 (qspi2: 14), Magic/KLayout DRC, LVS, antenna,
XOR 0, max_ss setup -4.24 ns (qspi2 -5.68), hold clean, IR drop step passed
(qspi2 stopped there on PSM-0069), utilisation 0.856.

## ECO chain

`chain_local.sh` with the qspi2 stage-2 settings (`BASE_SS_WS=-4.247`, full
diamond legaliser, no slew/cap margin).

1. rip: 10 nets, route DRC 0.
2. Timing ECO, one round (424 upsizes, 7 hold buffers): extracted max_ss setup
   -4.25 -> +6.73 ns, route DRC 0.
3. Antenna ECO 2 stopped: one pin (`wire1555/I`) had no filler slot within the
   default 25 um. Rerun from this stage with `ECO_MAX_DIST_UM=40`
   (`SKIP_RIP=1 SKIP_TECO=1`): 22 diodes, clean.
4. Slew ECO, then antenna ECO 3 left one pin after three rounds:
   `u_interconnect._0857_/I` (buf_1) on `net731`, Metal3 side-area ratio 586
   against 400. Diodes cannot fix it: Metal3's limit is
   `ANTENNADIFFSIDEAREARATIO 400`, the with-diode limit. Tried and rejected:
   - plain rip and reroute: same route, same 586;
   - upsize to buf_2 in place (gate 0.4985 -> 1.102 um^2, ratio ~265): its Z pin
     lands under the x = 381.08 Metal2 stripe (DPL-0010);
   - move the buf_2 (`scripts/up0857.tcl`): nearest stripe-clear gap is 235 um
     away, which lengthens the same wire.

   Fixed with `scripts/rip_jump.tcl` (`rip.tcl` plus
   `repair_antennas -jumper_only -ratio_margin 20` on the global route of the
   ripped nets): antenna 0, route DRC 0 over the whole layout. `rip.tcl` also
   removed two flow diodes beside a stripe column and rerouted their nets, as it
   does for every run.
5. `chain_tail.sh` from that layout: RCX STA, LibreLane sign-off, PDN bridges,
   KLayout full deck.

## Sign-off `ace_hz_qspi3_signoff`

| | max_ss | nom_tt | min_ff |
|---|---|---|---|
| setup worst slack (ns) | **+6.70** | +26.56 | +27.92 |
| hold worst slack (ns) | +1.64 | +0.67 | **+0.25** |

| check | ace_hz_qspi3_signoff | ace_hz_qspi2_signoff |
|---|---|---|
| setup / hold violations | 0 / 0 | 0 / 0 |
| route DRC | 0 | 0 (after the notch patch) |
| Magic / KLayout DRC | 0 / 0 | 0 / 0 |
| LVS | 0 | 0 |
| antenna | 0 | 0 |
| KLayout full deck, bridged GDS | 0 | 0 |
| disconnected pins | 2 (known) | 2 |
| IR drop worst | 0.44 mV | - |
| max slew / max cap (max_ss) | **68** / 214 | 97 / 230 |
| utilisation | 0.862 | 0.867 |

The two Metal2 notch DRCs at the PDRV0 pins that qspi2 needed
`patch_notch.tcl` for did not appear. Slew/cap stay under the 14 Dec waiver
(#49, closed as waived); of the extracted max_ss cap items, 136 are data nets.

## Timing derate

Tim's `pd/flow-improvements-2026-12-17` corrects
`set_timing_derate [expr 1+[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]` in
`grouper_chip_core.sdc` to float division. In this flow LibreLane passes the
value as `5.0`, so the derate already applies: sign-off STA logs "Setting
timing derate to: 5.0%" and the written SDC carries 0.95 / 1.05. The fix only
matters if the value is ever given as an integer. Effect on this layout
(`scripts/derate_sta.sh`, extracted, after the slew ECO):

| corner | setup, derate 0 | setup, 5 % | hold, derate 0 | hold, 5 % |
|---|---|---|---|---|
| max_ss | +11.74 | +6.77 | +2.35 | +1.65 |
| nom_tt | +24.20 | +23.92 | +1.03 | +0.67 |
| min_ff | +26.55 | +26.39 | +0.47 | +0.25 |

## Outputs

- Sign-off run: `build/pnr_qspi3/signoff-ace_hz_qspi3_signoff/grouper/librelane/classic/runs/ace_hz_qspi3_signoff/final`
- Bridged GDS: `build/pnr_qspi3/out/bridges/grouper_soc_chip_core.gds`

`final/` now holds this layout (flow views from the sign-off run, `final/gds`
the bridged GDS, sha256 `026f22f7…`; ROM image md5 `5c4d4f24…`, as committed).

LEC of the netlist against the RTL: PASS. Physical checks as for `hzfix` are
still to do on this layout.

## Gate-level simulation

On the sign-off netlist, zero-delay unless noted, firmware loaded over JTAG
(the loader from `work/lec-check`, merged in a scratch worktree):

| Run | Flops at power-up | Result |
|---|---|---|
| boot (pads, ROM greeting, RAM round trip) | random | 4/4 pass |
| JTAG (halt, inspect, debug resets, `dmihardreset`) | random | 3/3 pass |
| `hello_world`, `uart_echo`, `uart_irq`, `gpio_regs` | 0 | 4/4 pass |
| `fibonnaci`, `stdlib_fmt_conv`, `stdlib_fmt_width` | 0 | 3/3 pass |
| `rom_oob` | 0 | pass (rerun after the testbench fix below; the netlist ROM's CRC matches the committed image) |
| `stdlib_mem`, `stdlib_str`, `stdlib_strtoul` | 0 | 3/3 pass |
| `qspi`, `qspi_mem`, `qspi_xip` | 0 | 3/3 pass |
| `spi_m`, `reset_inflight`, `gpio_echo` | 0 | 3/3 pass |
| boot with max_ss SDF / min_ff SDF | random | still running at the time of writing: past the ROM greeting, no failure so far |

Every `sw/tests` image except `debug_heartbeat` (picorv32 only), `qspi_dbg`,
`qspi_bench`, `bus_fault` and `gpio_sync` was run. `psram_boot` was not run at
gate level.

## Verification review follow-up (17 Dec 2026)

An adversarial review of the verification found eight gaps. What was done
about each:

1. **Planned rows.** All 18 rows marked planned are closed or downgraded with
   a reason. New tests: SPI master wire timing, a push stall followed by an
   ERROR, the DATA store cross and the FIFO depths 2/8; `test_bus_fault.c`
   (`V-IC-CHK-006`); `test_gpio_sync.c` with `drive_gpio_sync()` (random input
   phases against the synchronisers and their bypass); the UART pending levels;
   block benches for `reset_controller`, `io_ss` and `ram_ss`; a N25Q032A model
   and its single/quad read test; the QSPI section-1a cross
   (`test_qspi_cross.py`: 128 command bins checked on the wire, mode × CLKDIV,
   every refusal reason alone and together, W1C against DONE). Each new test was
   run against an RTL mutant and failed. `V-SPIM-CHK-003` stays partial: see
   2 below.
2. **New RTL findings, RTL unchanged.** SPIM-ISSUE-034: at `CLKDIV` 0 MOSI
   changes on a sampling edge once per byte. SPIM-ISSUE-035: in mode 3 the last
   sampling edge coincides with CS_N rising. The firmware uses mode 0 at
   `CLKDIV` 1 and is not affected. Both are pinned by expect_fail tests.
   Fixing them means re-hardening.
3. **CI legs.** Ten new legs: `ahb_qspi_cross`, `ahb_qspi_n25q`,
   `ahb_spi_m_depth2/8`, `reset_controller_directed`, `io_ss_directed`,
   `ram_ss_directed`, `sw_bus_fault`, `sw_gpio_sync`, `sw_hello_world`.
   `debug_heartbeat` has none: it needs the picorv32 debug unit.
4. **fail_ok legs.** None left. `ahb_uart_mdv` failed about one seed in twenty
   because the random-baud picker allowed 8 Mbaud, which the divider runs 22 %
   slow at 100 MHz. The picker now drops rates more than 2 % off, and 20/20
   seeds pass. `ahb_spi_s_directed` passes 25/25.
5. **Formal and the cone check in CI.** New `formal` job: oss-cad-suite
   2026-12-16, `make formal-ci` (`hready_cone.sh` plus every task under about
   5 min). The SPI master harness is now in `FORMAL_TASKS`. Locally `make formal-ci` passes: the cone check on both blocks and 23/23 tasks (28 min serial).
6. **Coverage gate.** `.github/coverage-floors.yaml` sets per-leg floors one
   point under a measured baseline for the 12 block legs that collect coverage.
   `run_target.py` fails a leg below a floor, or one with a floor but no data.
   Functional coverage is the `Cross` collectors in the new tests, each of
   which fails on a hole.
7. **Bounded CPU/SoC proofs.** Induction was tried on `cpu_ss` and
   `periph_ss`. On `cpu_ss` the data-phase and checker-history invariants make
   `LOCAL_OKAY` inductive, but the counterexample moves on to the bank register
   and the peripheral write-data hold, and `periph_ss` fails the same way. Full
   induction is open. The invariants are kept, are true, and pass in the
   bounded tasks; `cpu_ss` also passes BMC at depth 40, twice the CI bound
   (`full` 19 min, `no_reset` 15 min). The QSPI `live` and `data` proofs did not converge in
   7 h: no counterexample within 126 and 46 cycles.
8. **GLS in CI** gains `qspi`, `qspi_mem`, `qspi_xip`, `uart_irq`, `rom_oob`
   and `reset_inflight`. This branch's runner loads over the UART (hours per
   image), so they have not been run with it. The JTAG loader would cover
   every image.

Also:

- **V-ROM-CHK-002.** The committed ROM image cannot be rebuilt in CI. It came
  from GCC 16.1.0 on the cluster, one `andi` shorter than the pinned GCC
  14.2.0-3 build of the same source. `check_boot_rom.sh` (CI job `boot-rom`)
  therefore pins both hashes in `sw/boot/boot.ref`. One side effect: RTL
  simulations run the GCC 14 image, not the silicon one, while GLS runs the
  silicon image.
- **`drive_rom_oob` at gate level** read `boot.hex` from the run directory,
  which only the RTL flow provides, so it crashed. It now falls back to the
  committed image (the netlist's).

Not verified: none of the CI changes has run on GitHub (no push), and the
oss-cad-suite download URL and the Linux xPack's ROM hash are untested.
