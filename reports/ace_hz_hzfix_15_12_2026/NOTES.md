# ace_hz_hzfix_signoff: the incremental update (15 December 2026)

`final/` on this branch (and on `dev`) is the `hz/ace-8k` RTL hardened in the ACE slot (1620 × 1620 µm, 10 MHz),
taken through kingmohd's ECO chain (`reports/ace_hz_int_15_12_2026/NOTES.md`) and signed off. It replaces the
taped-out `ace_hz_int_signoff` views on `dev` only; `main` still holds those.

The RTL is `work/tapeout-int` with `hz/ace-8k`'s fixes for #44, #45 and #53 in place of tapeout-int's own, plus the
UART L1/L3 and SPI master CTRL/CMD byte-lane fixes. `hw/rtl/` is identical to `hz/ace-8k`, and to the tree PnR ran on.
How it differs from the taped-out chip: `docs/system/known-issues.md`.

## Results

| Check | `ace_hz_hzfix_signoff` | taped out (`ace_hz_int_signoff`) |
|---|---|---|
| Setup WS max_ss / nom_tt / min_ff | **+0.155** / +26.39 / +27.83 ns | +0.885 / +26.32 / +27.78 ns |
| Hold WS max_ss / nom_tt / min_ff | +1.302 / +0.522 / **+0.189** ns | +1.202 / +0.469 / +0.154 ns |
| Setup / hold violations | 0 / 0 | 0 / 0 |
| Route DRC, Magic DRC, KLayout DRC (flow) | 0 / 0 / 0 | 0 / 0 / 0 |
| LVS (flow) | 0 | 0 |
| Antenna | 0 | 0 |
| KLayout full deck on the bridged GDS | 3: M4.4, M5.4, MT.3 (die coverage; chip-level fill) | same 3 |
| LVS extracted from the bridged GDS | Circuits match uniquely (31,324 devices, 31,325 nets) | match (29,884 devices) |
| Max slew / max cap at max_ss | 23 / 109 | 25 / 160 |
| Utilisation | 85.3% | 85.4% |

`final/gds/grouper_soc_chip_core.gds` is the bridged GDS, sha256
`09d24a3032a0dd072140990cc32945774cb6919a01eb0160e4e83d033cc0d9a6`. Every other view is the sign-off run's.

**Gate-level simulation.** Zero-delay boot tests on `final/nl` with flops powered up random (job 10451): 4/4 pass
(`test_reset_pad_controls`, `test_boot_greeting`, `test_ram_roundtrip`, `test_ram_banks`). This boots the ROM image in
the layout. The 0 and 1 power-up runs were not done, by decision.

## Boot ROM

`pnr_slim.sh` rebuilds the boot ROM at synthesis time with the machine's compiler. On the cluster that is GCC 16.1.0,
so the ROM in this layout is `boot.vmem` md5 `5c4d4f24…` (71 words), not the committed `1263d5cc…` (72 words, xPack GCC
14.2.0). The source is the same; GCC 16 drops one redundant `andi x, x, 255` after an `lbu` in the command loop, and
everything after it moves up 4 bytes. `sw/boot/boot.{hex,vmem,meta.vh}` are now the layout's image, so RTL simulation
runs the mask ROM. `pnr_slim.sh` and `pnr_icg.sh` now harden the committed image and only rebuild it with `REBUILD_ROM=1`.

## How it was built

| Step | Job | Result |
|---|---|---|
| Base PnR, `pnr_slim.sh config_ace_hz.yaml ace_hz` | 10423 | max_ss setup −6.68 ns (71 paths, all Hazard3 `frontend` → `regs`/`csr_u`); 4 route-DRC shorts (`cpu_ss_ahb_s_if_HSIZE[2]` on the VDD stripe); one antenna diode shorting a stripe edge |
| Rip stripe-edge diodes and short nets, reroute (`scripts/rip.tcl`) | 10440 | 4 diodes removed, 5 nets rerouted, route DRC 0 |
| Timing ECO, 1 round, `ECO_SETUP_MARGIN=4.0`, `ECO_KC_SS=3.0` (`scripts/chain.sh`) | 10440 | max_ss setup +2.44 ns. Margin 2.5 (job 10439) gave +1.26 ns and left an antenna pin |
| Antenna ECO (`ANTENNA_ECO2`) | 10440 | 1 → 0 |
| Slew ECO (`scripts/upsize.tcl`, `scripts/apply.tcl`) | 10441 | 16 resizes, 11 `buf_8`; slew nets 19 → 2 on the estimate; max_ss setup falls to +0.16 ns |
| Antenna ECO (`ANTENNA_ECO3`) | 10441 | 2 → 0 |
| `librelane/classic/eco/signoff_eco.sh`, from `OpenROAD.CheckAntennas-1` | 10441 | table above |
| PDN bridges, KLayout full deck (`scripts/chain2.sh`) | 10441 | 3 coverage rules |
| LVS from the bridged GDS, OpenSTA re-check (`scripts/hzfix_check.sh`) | 10452 | match; STA as above |

Files: `signoff_metrics.json`, `eco_10441_summary.txt`, `eco_rcx_sta.txt`, `recheck_10452_summary.txt`. The scripts
in `scripts/` use the cluster's `/foss/designs` staging paths.

## Submission checks (2026-12-15)

- **#49 slew/cap waived:** [`WAIVER_49_slew_cap.md`](WAIVER_49_slew_cap.md). 0 violators against the cell libraries' own limits at every corner (job 10464, `drv_lib_10464.txt`).
- **Organisers' tools** (job 10463, `organisers_check_10463/`): the generated ACE DEF matches ours on all 240 pins; `chipathon-audit --strict` and `validate-info` pass.
- **SRAM spice moved out of the submodule:** the organisers' downloader fetches files from raw.githubusercontent.com, which 404s inside a submodule, so `lvs_config.json` now names `hw/pd/lvs/gf180mcu_ocd_ip_sram__sram1024x8m8wm1.spice` (a byte-identical copy of the file at `ip/gf180mcu_ocd_ip_sram` `145d144`).
