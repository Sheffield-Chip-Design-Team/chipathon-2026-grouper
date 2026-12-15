# `ace_hz_eco_15_12_2026`: Hazard3 ACE build, timing + antenna + slew ECO, signed off

This is the full Hazard3 build in the 1620 x 1620 um ACE slot at 10 MHz. It comes from `hz/ace-8k`:
Hazard3 + JTAG, QSPI, SPI master, 8 KiB on eight SRAM macros, 20 GPIO.

It was run locally (macOS) on 2026-12-14/15 from branch `work/hz-formal` (base commit `527ebd9`).
The tools were LibreLane 3.1, the OpenROAD 26Q4 from the EDAs nix shell, and a yosys-slang plugin built
against LibreLane's pyosys 0.70.

**Signed-off run: `librelane/classic/runs/ace_hz_eco_final`.** Run directories and `build/` are not committed;
the local ECO scripts are in `scripts/`. They read and write under `build/` and are a record of what
was run, not a maintained flow.

## Signoff

Sign-off resumed LibreLane from `OpenROAD.CheckAntennas-1`, the post-route antenna check. So antenna,
route DRC, disconnected pins, fill, RCX, STA, IR drop, both DRC decks, XOR, LVS and the DRV
checkers were all re-measured on this layout; none of them are carried over from the base run.

| Check | Base `ace_hz` | Signed off `ace_hz_eco_final` |
|---|---|---|
| Setup, `max_ss` / `nom_tt` / `min_ff` | **-2.91** (24 paths) / +26.4 / +27.8 ns | **+0.26** / +26.1 / +27.6 ns |
| Hold, `max_ss` / `nom_tt` / `min_ff` | +1.63 / +0.64 / +0.24 ns | +1.58 / +0.72 / +0.30 ns |
| Route DRC, Magic DRC, KLayout DRC | 0 / 0 / 0 | 0 / 0 / 0 |
| KLayout DRC, full deck, on the bridged GDS | not run | **0** (6 + 6 bridges, 3008 cuts) |
| LVS (errors / unmatched nets, pins, devices) | 0 | **0 / 0 / 0 / 0** |
| Antenna (nets / pins), XOR | 0 / 0, 0 | 0 / 0, 0 |
| Disconnected pins | 2, non-critical | 2, non-critical (same pads) |
| Max slew, `max_ss` / `nom_tt` / `min_ff` | 38 / 14 / 0 | **13 / 0 / 0** |
| Max cap, `max_ss` / `nom_tt` / `min_ff` | 121 / 76 / 63 | 153 / 85 / 62 |
| Worst IR drop | - | 0.52 mV |
| Std cells | 37,650 | 38,221 (69% util.) |

In the base run, the `max_ss` setup failures are all Hazard3 frontend -> CSR / register-file paths.

**Slew and cap are measured against LibreLane's PDK defaults, not the library.** Those defaults are
`MAX_TRANSITION_CONSTRAINT 3` ns and `MAX_CAPACITANCE_CONSTRAINT 0.2` pF
(`gf180mcu/.../librelane/gf180mcu_fd_sc_mcu7t5v0/config.tcl`). The `ss` library's own limits are
`max_transition` 15.6 ns and a per-pin `max_capacitance`:

- The worst remaining slew is 3.8 ns, which is in the library's characterised range.
- Every cap violator is within its driver's library `max_capacitance` (checked for all 155 before the slew ECO).
- Most cap violators are CTS clock buffers and the flow's own `wire*` / `max_cap*` repair buffers.

## How it got there

1. **Base PnR:** `pnr_slim.sh config_ace_hz.yaml ace_hz`.

2. **Timing ECO:** `eco/timing_eco.sh` with `ECO_ROUNDS=1`, the variant-D wire-cap factors
   (`ECO_KC_*` 2.72 / 2.38 / 2.09), and
   **`ECO_KEEPOUT_X_UM="290.92 295.96 651.56 656.60 1463.00 1468.04"`**.
   - Without the keep-outs, every reroute shorts signals to the VSS Metal2 strap at x 651.56-656.60.
     That strap is missing from `config_ace_hz.yaml`'s `ROUTING_OBSTRUCTIONS`; the other two straps are there.
   - Round 2 stops on `RSZ-0074`.

3. **Antenna ECO:** `eco/antenna_eco.sh` with the same keep-outs.
   - The timing ECO's reroute had left 23 antenna violations.
   - Three rounds brought that to 1: `net1565`, a ~340 um vertical Metal2 spine. That is a side-area
     violation, so the three diodes it got cannot fix it.

4. **Slew ECO** (`scripts/upsize.tcl` + `scripts/apply.tcl`, in this directory).
   - `timing_eco.sh` with `ECO_SKIP_SETUP=1` could not do this step:
     - it stops on `RSZ-0074` net after net in the Hazard3 decompressor;
     - its global-route estimate shows 0 slew violations where RCX shows 64.
   - The local scripts work from RCX parasitics instead (`max_ss`). They upsize the driver of each
     slew-violating net, or add a `buf_8` at the load centroid when the driver is already the largest
     size. That came to 19 upsizes and 7 buffers.
   - Analysis and the edits run in separate OpenROAD processes. After `extract_parasitics`, a
     `detailed_route` in the same process fails with `DRT-1010` (non-orthogonal wire) on untouched nets.
   - `insert_buffer` segfaults on a routed net, so the buffers are built by hand in odb.

5. **Reroute of `net1565` on Metal4** (`scripts/rip3.tcl`).
   - The net's pins are moved to a fresh net, then incremental GRT runs with signal layers Metal3-Metal5.
     Detailed routing runs with the normal Metal2-Metal5 range.
   - Destroying the wire, or a disconnect/reconnect, does *not* make incremental GRT re-guide the net.
     One attempt left the net with no wire at all. Antenna and DRT both passed it; only LVS caught it.
     The script now refuses to write an odb in which any net with two or more pins has no wire.

6. **Filler power pins.** The ECO scripts re-insert fillers after `global_connect`, so about 29.7k
   fillers end up with `VDD`/`VNW`/`VSS`/`VPW` unconnected in the db.
   - The layout is fine, but netgen merges them into `_noconnect_` nets and mis-pairs the tie-driven
     pad-control pins: 67 unmatched pins, 88 errors.
   - Fix: `add_global_connection` for the four pins plus `global_connect`, then rewrite nl/pnl/def/odb.
     Any `timing_eco.sh` or `antenna_eco.sh` output from before `7caa8d8` needs this before sign-off;
     `7caa8d8` on `hz/ace-8k` fixes the scripts the same way.

7. **Sign-off** from `OpenROAD.CheckAntennas-1` (`scripts/signoff_final.sh`).
   - `--from OpenROAD.CheckAntennas` matches the *post-GRT* antenna step and re-runs
     `RepairDesignPostGRT`, which then fails on `RSZ-0074`.

8. **PDN bridges** (the repo's `scripts/build_ace_pdn_bridges.py`), then the full KLayout DRC deck on the bridged GDS.

## Still open

- **Pin template:** it is still the placeholder from `make_ace_hz_def.py`. The organisers' 30-pad DEF
  has to replace it before submission. The committed `A12_ACE.def` is the organisers' 22-pad version
  (16 GPIO, no JTAG). A 30-pad one has to come from the organisers' generator
  (`d-m-bailey/chipathon2026-integration`, `project-def-A12/ACE`) with an updated pad list.
- **Slew/cap:** 13 slew pins and 153 cap pins at `max_ss` against the 3 ns / 0.2 pF defaults (see above).
  Either accept them in the config, or set `MAX_TRANSITION_CONSTRAINT` / `MAX_CAPACITANCE_CONSTRAINT`
  to justified values.
- **Boot ROM:** `ace_hz` was synthesised with a boot ROM rebuilt from current sources by the local
  xPack GCC 14.2.0. The committed `sw/boot/boot.vmem` predates the 8 KiB RAM change (its stack sits
  at 4 KiB).
