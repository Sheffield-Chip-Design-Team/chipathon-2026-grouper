# `ace_lite_icg_08_12_2026`: job 9735 (lite build in the ACE slot, GF180_ICG)

SGE job 9735 (`ace-lite-icg`). It ran `librelane/classic/pnr_slim.sh config_ace_lite.yaml ace_lite`
on gaming-pc on 2026-12-08, took 37 min and exited 0. The source matches commit `f6ea749`.
This run is now the repo's `final/`. It replaces job 9637 (`librelane/classic/results/slim_lite_10MHz_07_12_26`).

- **Design:** `grouper_soc_chip_core`, `GROUPER_LITE` (4 KiB SRAM on four macros), 10 MHz.
- **Clock gating:** the `GF180_ICG` clock gate.
- **Floorplan:** the chipathon ACE slot is 1620 x 1620 um, with pins from the organisers' DEF.

## Signoff

| Check | Result |
|---|---|
| Route DRC, Magic DRC, KLayout DRC, LVS, antenna, XOR, power grid | 0 |
| Setup, `max_ss` / `nom_tt` / `min_ff` | clean, +30.5 / +60.3 / +68.6 ns |
| Hold, `max_ss` / `nom_tt` / `min_ff` | clean, +2.21 / +1.00 / +0.44 ns |
| Max cap / fanout | 0 |
| **Max slew** | **272 (`max_ss`), 32 (`nom_tt`), 0 (`min_ff`): still open** |
| Std cells / macros | 33,142 / 4 |
| Utilisation | 34% std cells, 50% with macros |
| Wirelength | 1.20 m |
| Worst IR drop | 30 uV |

Compared with job 9637, max slew falls from 1335 to 272 violations and the setup margin at `max_ss` grows from 16.5 to 30.5 ns.

## Estimated maximum clock

This is worked out from slack at a 100 ns period. It has not been re-run at a tighter period.

| Corner | Minimum period | Fmax |
|---|---|---|
| `max_ss_125C_3v00` | ~69.5 ns | ~14 MHz |
| `nom_tt_025C_3v30` | ~34.5 ns | ~29 MHz |
| `min_ff_n40C_3v60` | ~31.4 ns | ~32 MHz |

One path is critical at every corner. It starts at the CPU flop `u_cpu._15220_` and ends at the UART RX and SPI master RX FIFOs (77 ns at `max_ss`). It probably goes through a heavily loaded net, which may also account for some of the slew violations.

## Files

- **`timing-summary.rpt`:** post-PnR STA across all corners.
- **`violators_*.rpt`:** the violator lists, mostly max slew.
- **`manufacturability.rpt`, `metrics.{csv,json}`:** signoff results and run metrics.
- **`flow.log`, `warning.log`, `error.log`:** LibreLane logs. The step logs are named after their step.
- **`grouper_soc_chip_core_final_render.png`:** LibreLane's KLayout render.
- **`grouper_soc_chip_core_layout.png`, `grouper_soc_chip_core_bridges_layout.png`:** 2400 x 2400 renders of the final and bridged GDS, made on the grid with the `gds-plot-sge` skill (jobs 9739 and 9740).
- **`grouper_soc_chip_core.bridges.gds`:** the GDS after `scripts/build_ace_pdn_bridges.py` has bridged the template's west-edge Metal2 VDD and VSS fingers up to the core ring (6 + 6 bridges, 3008 cuts). **LVS does not check this file and it has not been DRC'd yet.** `final/gds/` is the signed-off GDS without the bridges.
- **`job-9735.sh`:** the job script.

## Open items

- Max slew at `max_ss` and `nom_tt`.
- In `Odb.ApplyDEFTemplate`, the template's DIEAREA reads 16200 x 16200 against the design's 1620 x 1620, probably a units mismatch. Check that the pins landed where the organisers' DEF puts them.
- 2 floating nets (`RSZ-0020`).
- CTS finds no paths for some UART flop clock pins (`CTS-0179`).
- DRC the bridged GDS.
