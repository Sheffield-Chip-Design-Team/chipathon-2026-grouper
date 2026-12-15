---
title: "The physical flow"
---

Run these inside `nix-shell`. `make clone-pdk` fetches the PDK once.

| Command | Builds | Output |
| --- | --- | --- |
| `make classic CONFIG=config_ace_hz.yaml` | the Hazard3 `grouper_soc_chip_core` macro in the ACE slot | `librelane/classic/runs/ace_hz/` |
| `make classic-synth CONFIG=config_ace_hz.yaml` | synthesis only |  |
| `make classic` | the picorv32 `GROUPER_LITE` build (`config_slim.yaml`) | `.../runs/slim/` |
| `make chip SLOT=1x1` | padring top level, `chip_top` | `final_chip/` |

`make classic` runs `librelane/classic/pnr_slim.sh`, which synthesises, ties off the clock-gate test pins and patches
clock-tree synthesis to build trees behind the clock gates. Calling `librelane` directly on these configs skips those
steps.

The ACE configuration defines `GF180_ICG` (the PDK clock-gate cell) and `ROM_INIT_CONST` (the boot ROM as constant
logic). The signed-off run `ace_hz_eco_final` adds timing, antenna and slew ECOs on top; see
`reports/ace_hz_eco_15_12_2026/NOTES.md` on `work/hz-formal`.

After changing synthesis settings, run gate-level simulation (`hw/pd/gl/gls_job.sh`). DRC, LVS and timing were all
clean once on a netlist that did not boot (`SYNTH_ABC_DFF: true`).

The pin template in `config_ace_hz.yaml` is a placeholder from `hw/pd/integration/A12/make_ace_hz_def.py`. The
organisers' 30-pad DEF has to replace it before submission (#48).
