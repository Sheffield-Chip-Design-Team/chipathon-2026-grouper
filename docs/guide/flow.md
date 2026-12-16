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
logic). The taped-out run `ace_hz_int_signoff` adds diode rip-up, timing, antenna and slew ECOs on top, then
`librelane/classic/eco/signoff_eco.sh` re-runs sign-off and `scripts/build_ace_pdn_bridges.py` adds the PDN bridges;
see `reports/ace_hz_int_15_12_2026/NOTES.md`.

After changing synthesis settings, run gate-level simulation (`hw/pd/gl/gls_job.sh`). DRC, LVS and timing were all
clean once on a netlist that did not boot (`SYNTH_ABC_DFF: true`).

The pin template in `config_ace_hz.yaml` is `hw/pd/integration/A12/project_defs/ACE/A12_ACE.def`, the DEF the
organisers' padframe flow writes for the ACE slot from `info.yaml`. Regenerate it with their tools if the pin list changes.

The wrappers also install power-stripe placement keepouts for antenna diodes. Old placement checkpoints without these keepouts must restart at global placement or earlier. The SDC now applies timing percentages with floating-point arithmetic; the previous integer expression silently applied unity derates for a configured 5%. Historical final metrics have not been re-signed-off under this correction. See [CTS and diode-placement lessons](pnr-lessons.md) for the measurements, experimental operating targets and remaining timing work.
