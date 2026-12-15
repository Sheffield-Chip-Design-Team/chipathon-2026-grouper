# `ace_hz_int_signoff`: Hazard3 ACE build with the tapeout fixes, signed off (placeholder pins)

Branch `work/tapeout-int` (off `work/hz-formal`). This run carries the fixes for
#44, #45, #46, #47, #50, #51, #52 and #53. It is signed off on the **placeholder
pin template**, so it shows that the RTL, the floorplan and the ECO/sign-off
procedure all work. It is **not** the layout to submit: see "Before submission".

## Signoff (LibreLane from `OpenROAD.CheckAntennas-1`, everything re-measured)

| Check | `ace_hz_int_signoff` | previous `ace_hz_eco_final` |
|---|---|---|
| Setup `max_ss` / `nom_tt` / `min_ff` | **+0.89** / +26.3 / +27.8 ns | +0.26 / +26.1 / +27.6 |
| Hold `max_ss` / `nom_tt` / `min_ff` | +1.20 / +0.47 / +0.15 ns | +1.58 / +0.72 / +0.30 |
| Route / Magic / KLayout DRC | 0 / 0 / 0 | 0 / 0 / 0 |
| LVS errors / unmatched nets, pins, devices | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 |
| Antenna nets / pins, XOR | 0 / 0, 0 | 0 / 0, 0 |
| Disconnected pins | 2, non-critical | 2, non-critical |
| Worst IR drop | 0.47 mV | 0.52 mV |
| Max slew `max_ss` / `nom_tt` / `min_ff` | 30 / 0 / 0 | 13 / 0 / 0 |
| Max cap `max_ss` / `nom_tt` / `min_ff` | 154 / 84 / 58 | 153 / 85 / 62 |
| Std cells, utilisation | 38,811, 71% | 38,221, 69% |
| PDN bridges | 6 VDD + 6 VSS, 3008 cuts | same |
| KLayout DRC, full deck, on the bridged GDS | **0** (485 s) | 0 |

Full metrics: `signoff_metrics.json`. RCX STA of the ECO output: `eco_rcx_sta.txt`.

**Slew/cap waiver.** Both are counted against LibreLane's PDK defaults
(`MAX_TRANSITION_CONSTRAINT` 3 ns, `MAX_CAPACITANCE_CONSTRAINT` 0.2 pF), not the
library. Worst `max_ss` slew is 3.67 ns (`core.regs._4141_/ZN` and the
`slew_buf_2` it drives); the `ss` library's `max_transition` is 15.6 ns. The cap
violators still have to be re-checked against each driver's library
`max_capacitance` (all were within it last time).

## How it got there

1. **Base PnR**: `pnr_slim.sh config_ace_hz.yaml ace_hz`, with all 32 Metal2
   stripes in `ROUTING_OBSTRUCTIONS` (#46). Setup `max_ss` −4.34 ns. The flow's
   own post-route antenna diodes landed under stripe edges: 22 shorts, then
   `PSM-0069` at IR drop.
   - *Placement* blockages under the stripes (`FP_OBSTRUCTIONS`) were tried and
     dropped: CTS legalisation failed in the dense top band (86 overlaps).
2. **Rip** (`scripts/rip_int.tcl`, `rip_int2.tcl`): delete the 13 flow diodes
   within 0.6 µm of a stripe, move each affected net's pins to a fresh net
   (keeping the name) so incremental GRT re-guides it, then detailed route with
   Metal2 blockages at each stripe's own box. Not full-height columns: those
   block the SRAM pins above and below the partial stripes.
3. **Timing ECO** (`scripts/eco_int_timing.sh`): `ECO_SETUP_MARGIN=2.5`,
   `ECO_KC_SS=3.0`, from the rip output. Setup `max_ss` −4.34 → **+1.35 ns**.
   - Without margin it stopped at −0.62, and 1 ns margin at −0.41. A second
     round on an ECO'd odb fails `RSZ-0074` on every retry (41 nets), so the
     margin has to be won in one round from the flow's odb.
4. **Pin notch patches** (`scripts/patch.tcl`): `gpio_10_PDRV0` and
   `gpio_17_PDRV0` tie outputs jog 0.32 µm below the pin, a same-net Metal2
   notch that DRT can't clear. Fixed with a 0.76 × 0.78 µm same-net Metal2 rect.
5. **Antenna ECO** (`antenna_eco.sh`, `ECO_NAME_BASE=ANTENNA_ECO2`): 1 pin → 0.
6. **Slew ECO** (`scripts/upsize.tcl` then `scripts/apply.tcl`, RCX-based):
   20 resizes and 9 `buf_8`; slew nets 25 → 2 on the estimate.
7. **Antenna ECO** again (`ECO_NAME_BASE=ANTENNA_ECO3`): 4 → 0 in two rounds.
8. **Views** (`scripts/final_views.tcl`, then `scripts/strip.tcl`): re-tie
   filler power pins, and **destroy the 34 routing obstructions** the ECO chain
   inherited from the DetailedRouting odb. Left in, IR drop fails `PSM-0069`.
9. **Sign-off** from `OpenROAD.CheckAntennas-1`, with the state from
   `39-odb-removeroutingobstructions` and `route__drc_errors` set from the last
   ECO detailed-route report (0). The base value (26) is otherwise inherited.
   `eco/signoff_eco.sh` now does both of these (`fb66c0c`).
10. **Bridges** (`scripts/build_ace_pdn_bridges.py`), then the full KLayout deck
    on the bridged GDS: 0 violations.

The scratch scripts in `scripts/` hold absolute paths from the local machine
(`/Users/el1mre/...`). Change those before reusing them.

The repo's ECO scripts changed with this run:
- `7ec9c00`: both ECOs block every Metal2 stripe at its own footprint (`ECO_BLOCK_M2_STRIPES`).
- `5d44334`: `ECO_NAME_BASE` for `antenna_eco.sh`.
- `fb66c0c`: `signoff_eco.sh` strips obstructions and takes route DRC from `ECO_SIGN_DRC`.

## Before submission

1. **Organisers' 30-pad DEF.** `FP_DEF_TEMPLATE` is still
   `A12_ACE_hz_placeholder.def`, and it sets the pins and the 6 + 6 power
   fingers at floorplan. A new DEF means a full rerun: steps 1-10. Point
   `build_ace_pdn_bridges.py`'s `template_def` at the same DEF.
   - The stripe list in `ROUTING_OBSTRUCTIONS` comes from the PDN and the SRAM
     macro placement, not the pins. Re-check it with
     `ODB=<GeneratePDN odb> openroad librelane/classic/scripts/list_m2_straps.tcl`
     if the PDN changes.
2. **GLS** on the final netlist (see below).
3. **Export** to `final/`: bridged GDS, all views from one run, `info.yaml` for
   Hazard3 with `drc_ready: true`.

## Jobs for the HPC (`homelab-sge`)

`RUN` is a LibreLane run dir holding `final/`. The tarball
`ace_hz_int_signoff_views.tar.gz` (sent separately) unpacks to
`ace_hz_int_signoff/{final,bridges,...}`. Copy it to NFS and set
`SRC` to a snapshot of `work/tapeout-int`.

Zero-delay GLS, all three flop power-up values (~1.4 h each locally):

```bash
RUN=<nfs>/ace_hz_int_signoff SRC=<nfs>/grouper FLOP_INIT=0,1,random \
  hqsub ... hw/pd/gl/gls_job.sh
```

Firmware on the netlist (one job per test runs in parallel; ~1 h+ each locally):

```bash
for t in hello_world uart_echo uart_irq gpio_regs gpio_echo spi_m qspi \
         stdlib_fmt_conv stdlib_fmt_width stdlib_mem stdlib_str stdlib_strtoul \
         fibonnaci debug_heartbeat busfault_repro; do
  RUN=<nfs>/ace_hz_int_signoff SRC=<nfs>/grouper FW=$t FLOP_INIT=0 \
    hqsub ... hw/pd/gl/gls_job.sh
done
```

`gpio_echo` also fails at RTL on unmodified `hz/ace-8k` (5/6, line 71), so a
failure there is expected until that is triaged.

SDF delay sim, worst and best corner (`--sdf` does not combine with `--fw`):

```bash
for c in max_ss_125C_3v00 min_ff_n40C_3v60; do
  RUN=<nfs>/ace_hz_int_signoff SRC=<nfs>/grouper FLOP_INIT=random \
    SDF=<nfs>/ace_hz_int_signoff/final/sdf/$c/grouper_soc_chip_core__$c.sdf \
    hqsub ... hw/pd/gl/gls_job.sh
done
```

The full rerun with the real DEF: `pnr_slim.sh config_ace_hz.yaml ace_hz`, then
steps 2-10 with `eco/timing_eco.sh`, `eco/antenna_eco.sh` and
`eco/signoff_eco.sh` (`ECO_SIGN_DRC` = the last antenna ECO's `.drc`).
