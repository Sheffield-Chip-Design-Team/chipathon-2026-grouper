::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 9. Physical design

GF180MCU, `gf180mcu_fd_sc_mcu7t5v0` cells at 3.3 V.

| Config (`librelane/classic/`) | Die (um) | Status |
| --- | --- | --- |
| `config_slim.yaml` | 1675 x 1110 | Timing met at 10 MHz; route DRC, Magic and KLayout DRC, LVS clean. **1335 max-slew violations open** |
| `config_ace2.yaml` | 2235 x 2235, two 615 um corners blocked | Pins from the ACE2 DEF; SRAMs along the south edge. Not signed off |
| `config.yaml` | full build | Not re-run since the synthesis fix |
| `librelane/chip/` (`make chip`) | slot dependent | Synthesis only |

Results for the current netlist: `librelane/classic/results/slim_lite_10MHz_07_12_26/NOTES.md`.

On ACE2, the supplied power pins (Metal2, west edge) are not copied into the design; how the macro's power grid connects to them still needs deciding.

An APS6404L PSRAM allows chip select low for at most 8 us. At these SPI clock rates that is about one data byte per transaction, and the simulation model does not check it.
