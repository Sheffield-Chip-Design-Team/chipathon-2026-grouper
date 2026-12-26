# Grouper SoC gf180mcu Chipathon 2026 ASIC


> [!IMPORTANT]
> **`final/` holds the signed-off layout for submission** (`ace_hz_rh4c`):
> the Hazard3 RV32EMC SoC with JTAG debug, 8 KiB SRAM, UART, SPI master, QSPI
> (PSRAM), the register SPI slave, seven interrupt lines and 20 GPIO, in the
> 1620 × 1620 µm ACE slot at **10 MHz**.
> - **Timing:** setup and hold are met in all corners (+6.82 ns at max_ss, +0.33 ns hold at min_ff).
> - **Physical checks:** DRC (Magic, and the KLayout main deck), LVS and antenna are clean. LEC against the RTL
>   passes. Metal4/Metal5/MetalTop density is below the rule and needs the organisers' fill (#58).
> - **Power:** power enters only through the template's twelve supply fingers. EM is below 1.0× in every load
>   case, and static IR drop is under 0.2 %. 88 max-slew and 231 max-cap entries remain over the design limits
>   (3 ns, 0.2 pF), all within the library's own limits (#49).
> - **Organisers' audit:** `validate-info` and `chipathon-audit --strict` pass with no errors (22 December). The
>   full-chip DRC and LVS on the shared die are theirs to run.
>
> `final/gds/` is the PDN-bridged GDS. Provenance and checks:
> [`reports/ace_hz_rh4c_21_12_2026/NOTES.md`](reports/ace_hz_rh4c_21_12_2026/NOTES.md).
> How the chip works: [`docs/`](docs/index.md).

## Layout

The final GDS (`final/gds/`, `ace_hz_rh4c`), 1620 × 1620 µm, with the eight 1 KiB SRAM macros in two rows of four:

<p align="center"><img src="reports/renders/rh4c/all_layers.png" width="640" alt="Full layout, all metal layers"></p>

Metal1 grey, Metal2 orange, Metal3 red, Metal4 purple, Metal5 cyan, vias white.

| Cells and Metal1 | Metal2 | Metal3 |
|---|---|---|
| <img src="reports/renders/rh4c/layer_COMP_M1.png" width="260" alt="Cells (COMP) and Metal1"> | <img src="reports/renders/rh4c/layer_M2.png" width="260" alt="Metal2"> | <img src="reports/renders/rh4c/layer_M3.png" width="260" alt="Metal3"> |
| **Metal4** | **Metal5** | **Vias** |
| <img src="reports/renders/rh4c/layer_M4.png" width="260" alt="Metal4"> | <img src="reports/renders/rh4c/layer_M5.png" width="260" alt="Metal5"> | <img src="reports/renders/rh4c/vias.png" width="260" alt="Vias 1 to 4"> |

The vias image shows Via1 to Via4 together (the layout has no Via5 or MetalTop). Each via is drawn 0.35 µm wider per
side, because a signal via is smaller than one pixel at this scale. The SHaRC logo in the
corner of these seven images was added after rendering.

### Power network

VDD red, VSS blue. Metal4 straps run vertically and Metal5 straps horizontally. Supply enters only through the
twelve template fingers on the west edge, then spreads through the bridged stack along the bottom. The six
green bands are the Metal4 edge straps that tie the SRAM macros' supply tabs into the grid.

<p align="center"><img src="reports/renders/rh4c/power_overview.png" width="900" alt="Power network overview"></p>

Close-ups, from left to right:

- **West entry:** the fingers at x = 0, the under-ring stack and the bridges.
- **One SRAM edge strap:** the new Via3 arrays (green) dropping onto the macro's Metal3 supply tabs.

<p align="center"><img src="reports/renders/rh4c/power_zoom.png" width="900" alt="Power network close-ups"></p>

### Changes from the previous layout (signoff7)

Each layer of `final/` (`ace_hz_rh4c`) compared with the one it replaced on `main` (`ace_hz_em_signoff7`) by a geometric XOR:
grey is unchanged, **green** is only in rh4c, **magenta** is only in signoff7. The SRAM macros and the power network are
untouched; the changes are the re-placed standard cells, the new clock tree and the rerouted signals. In the Metal5 and
via images the coloured shapes are widened (2 µm and 1.5 µm) so that single wires stay visible; the areas are not.

| Layer | Unchanged | Added in rh4c | Removed from signoff7 |
|---|---|---|---|
| Cells (COMP) and Metal1 | 89 % | 164k µm² | 166k µm² |
| Metal2 | 86 % | 137k µm² | 137k µm² |
| Metal3 | 88 % | 120k µm² | 130k µm² |
| Metal4 | 74 % | 101k µm² | 103k µm² |
| Metal5 | 88 % | 69k µm² | 58k µm² |
| Vias 1-5 | 75 % | 13k µm² | 13k µm² |

"Unchanged" is the share of signoff7's area on that layer still in rh4c; most of it is the SRAM macros and the
power grid, which did not move.

| Cells and Metal1 | Metal2 | Metal3 |
|---|---|---|
| <img src="reports/renders/rh4c_vs_main/layer_COMP_M1.png" width="260" alt="Cells and Metal1 differences"> | <img src="reports/renders/rh4c_vs_main/layer_M2.png" width="260" alt="Metal2 differences"> | <img src="reports/renders/rh4c_vs_main/layer_M3.png" width="260" alt="Metal3 differences"> |
| **Metal4** | **Metal5** | **Vias** |
| <img src="reports/renders/rh4c_vs_main/layer_M4.png" width="260" alt="Metal4 differences"> | <img src="reports/renders/rh4c_vs_main/layer_M5.png" width="260" alt="Metal5 differences"> | <img src="reports/renders/rh4c_vs_main/vias.png" width="260" alt="Via differences"> |

The power network, from the two DEFs: all 817 VDD/VSS wires, 11,648 vias and the 12 supply fingers are the same.

<p align="center"><img src="reports/renders/rh4c_vs_main/power.png" width="640" alt="Power network differences: none"></p>

# Grouper SoC — Simulation Quick Start

## 1) Create + activate a virtual environment
```bash
python3.12 -m venv .env
source .env/bin/activate
```

## 2) Install python simulation dependencies
```bash
pip install -e .
```

## 3) Fetch the IP submodules and add the FuseSoC library
```bash
# Hazard3 (ip/hazard3), the SRAM macros (ip/gf180mcu_ocd_ip_sram) and the
# earlier CPU, picorv32 (ip/picorv32)
git submodule update --init --recursive
fusesoc library add grouper_soc .
```
The CPU is Hazard3. `grouper_soc.core` and the ASIC flow both read it from
`ip/hazard3`, so RTL simulation and PnR compile the same sources at a commit
pinned by git. FuseSoC scans this repo recursively, so nothing under `ip/` needs
a library entry of its own.

## 4) Run simulations

Every simulation is a FuseSoC `run` against a core and one of its targets.
`--no-export` keeps the sources in place instead of copying them into the work
root, which makes the paths in error messages point back at the real files.

### Lint (fastest sanity check, no simulation)

```bash
fusesoc run --no-export --target=lint sharc:soc_ip:grouper_soc
```

Verilator elaborates the whole SoC and stops. Seconds, and it catches an
unconnected port or an unelaboratable block before you spend minutes on a
build. Every peripheral has one too, e.g. `sharc:comms_ip:ahb_uart`.

### Top level, SystemVerilog testbench

```bash
fusesoc run --no-export --target=tb_top sharc:soc_ip:grouper_soc_tb
```

`sw/src/main.c` is too big for the 1 KiB ROM, so it is linked for RAM: the ROM
holds the bootloader, the testbench writes the image into the SRAM macros and
sends `B` to boot it. The run is good when the console reaches `Bye!`.

> [!IMPORTANT]
> The core is **`grouper_soc_tb`**, not `grouper_soc`. `grouper_soc` is RTL
> only — it has just `default` and `lint`, and no testbench of its own.

Other targets on this core: `tb_top_debug` and `tb_top_trace` add the
`ahb_debug` peripheral and `-DDEBUG` firmware (and the CPU trace). They still
link the firmware for ROM, so it does not fit and they do not currently build.

### Top level, cocotb testbench

```bash
fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
```

Same SoC, driven from Python (`hw/tb/top/test_soc.py`) rather than
SystemVerilog, so the testbench can drive stimulus and assert on pad state.
The main targets:

| Target | What it runs |
|---|---|
| `default` | the boot ROM image that is in the layout boots a firmware image preloaded into the SRAM |
| `boot` | the bootloader loads the firmware over the UART, then runs it |
| `hazard3` | boots over the UART, then halts and inspects the CPU over JTAG |
| `bringup` | the bench bring-up material in `sw/bringup/`, including OpenOCD |
| `psram_boot` | boots from the QSPI PSRAM |

`hw/tb/top/grouper_soc_directed.core` lists the rest.

### Running a specific firmware test

`FW_TEST` selects which top level in `sw/tests` gets built in place of
`sw/src/main.c`; `sw/scripts/build_fw.sh --list` shows what is available
(`fibonnaci`, `gpio_echo`, `spi_m`, `qspi`, `stdlib_str`, `uart_echo`, …).

```bash
FW_TEST=gpio_regs fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
```

`test_soc.py` keys off the same variable: most firmware only has to reach
`TEST_RESULT: PASS`, while some, such as `gpio_echo`, `uart_echo` and `qspi`, get
a dedicated test that drives the pads or the console. The tests that don't apply to the selected
firmware report as skipped, which is expected and is not a failure.

`FW_DEBUG=1` builds with `-DDEBUG` without switching target, and pairs with
`--target=debug`.

### Peripheral block-level tests

Each block has its own cocotb suite, independent of the SoC:

```bash
fusesoc run ahb_uart_directed        # UART, directed
fusesoc run ahb_uart_pyuvm           # UART, pyuvm
fusesoc run ahb_gpio_ctrl_directed   # GPIO, directed
fusesoc run ahb_qspi_directed        # QSPI, directed
fusesoc run ahb_spi_s_directed       # SPI slave
```

These are exactly what CI runs — see `.github/sim-ci-targets.yaml` for the
full matrix.

### Make shortcuts

```bash
make fusesoc-setup              # submodules + FuseSoC library, once
make lint
make tb-top
make sim-soc FW_TEST=gpio_regs  # SIM_TARGET=default|lite|debug|trace
make test-block BLOCK=uart      # or: make test-blocks
```

### Toolchain note

Anything at the top level builds firmware through `sw/scripts/build_fw.sh`, so
it needs a bare-metal RISC-V GCC on `PATH`. The default prefix is
`riscv64-unknown-elf-`; override it with `CROSS` if yours differs, e.g.
`CROSS=riscv-none-elf-`. It must support `-march=rv32emc -mabi=ilp32e`, which
is what the Hazard3 configuration in `cpu_ss.sv` (RV32EMC) requires — a toolchain
without that multilib fails with "Cannot find suitable multilib set". The
lint and peripheral targets above need no toolchain at all.

### Waveforms

Every simulation target writes a dump into its work root under
`build/<core>/<target>/`. View with GTKWave or Surfer.

## Running Implementation 

This repository contains a Nix flake that provides a shell with the [`leo/gf180mcu`](https://github.com/librelane/librelane/tree/leo/gf180mcu) branch of LibreLane.

Simply run `nix-shell` in the root of this repository.

> [!NOTE]
> Since we are working on a branch of LibreLane, OpenROAD needs to be compiled locally. This will be done automatically by Nix, and the binary will be cached locally. 

With this shell enabled, fetch the PDK once and harden the `grouper_soc_chip_core`
macro with the LibreLane classic flow:

```
make clone-pdk
make classic CONFIG=config_ace_hz.yaml        # the ACE slot build (Hazard3)
make classic-synth CONFIG=config_ace_hz.yaml  # synthesis only
```

Runs land in `librelane/classic/runs/<tag>/`.

Always pass `CONFIG=`. The default, `config_slim.yaml`, and the full `config.yaml` are from the picorv32 chip: they
don't list the Hazard3 sources that `cpu_ss.sv` now needs, so they no longer match the RTL.

`make classic` alone does not reproduce `final/`: the submitted layout also went through an ECO chain and its own
sign-off. The scripts and their order are in
[`reports/ace_hz_rh4c_21_12_2026/scripts/`](reports/ace_hz_rh4c_21_12_2026/scripts/README.md).

## View the Design

```
make classic-openroad CONFIG=config_ace_hz.yaml   # the same CONFIG= as the build
make classic-klayout CONFIG=config_ace_hz.yaml
```

The padring (`chip_top`) flow in `librelane/chip/` is separate:

```
make chip                             # SLOT=1x1|0p5x1|1x0p5|0p5x0p5
```

It saves its views to `final_chip/`. Only synthesis has been run; place-and-route
and signoff with the SRAM macros are untested.

## Verification and Simulation

RTL simulation is described under [Run simulations](#4-run-simulations). What has been verified, and what is
still owed, is in [`docs/system/verification.md`](docs/system/verification.md) and
[`docs/system/known-issues.md`](docs/system/known-issues.md).

Gate-level simulation of the netlist in `final/` runs through `hw/pd/gl/` (Icarus Verilog and cocotb), and
`hw/pd/lec/run_lec.sh` checks that netlist against the RTL.

> [!NOTE]
> `make sim`, `make sim-gl` and `make sim-view` still run the wafer.space template's counter test
> (`cocotb/chip_top_tb.py`), which has not been ported to this chip. Don't use them to check the design.

## Additional Requirements
- This flow requires at least python 3.12 (3.13 is the maximum version for fusesoc + cocotb)
- Verilator 5+ is required in PATH.
- A bare-metal RISC-V GCC in PATH, for the firmware build (see the toolchain
  note under "Run simulations"). `riscv64-unknown-elf-` by default, or set
  `CROSS` to whatever prefix yours uses. It must provide an `rv32emc`/`ilp32e`
  multilib. Only the top-level targets need it; lint and the peripheral
  block-level tests do not.

---

Part of **[SHaRC](https://sheffield-chip-design-team.github.io/SHaRC/)**, the University of Sheffield's student-led chip design group.
