# The flow

Run these inside `nix-shell`. `make clone-pdk` fetches the PDK once.

| Command | Builds | Output |
|---|---|---|
| `make classic` | `grouper_soc_chip_core` macro, `config_slim.yaml` | `librelane/classic/runs/slim/` |
| `make classic CONFIG=config_ace2.yaml` | the same on the ACE2 slot | `.../runs/ace2/` |
| `make classic CONFIG=config.yaml` | the full feature set | `.../runs/full/` |
| `make classic-synth` | synthesis only | |
| `make chip SLOT=1x1` | padring top level, `chip_top` | `final_chip/` |

`make classic` runs `librelane/classic/pnr_slim.sh`, which synthesises, ties off the clock-gate test pins and patches clock-tree synthesis to build trees behind the clock gates. Calling `librelane` directly on these configs skips those steps.

After changing synthesis settings, run gate-level simulation (`hw/pd/gl/gls_job.sh`). DRC, LVS and timing were all clean on a netlist that did not boot (`SYNTH_ABC_DFF: true`).
