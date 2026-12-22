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
| **Metal4** | **Metal5** | |
| <img src="reports/renders/rh4c/layer_M4.png" width="260" alt="Metal4"> | <img src="reports/renders/rh4c/layer_M5.png" width="260" alt="Metal5"> | |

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
# picorv32 (ip/picorv32) and the SRAM macros (ip/gf180mcu_ocd_ip_sram)
git submodule update --init --recursive
fusesoc library add grouper_soc .
```
FuseSoC scans this repo recursively, so `ip/picorv32/picorv32.core` is picked
up by the `grouper_soc` library — picorv32 does **not** need a library entry of
its own. The ASIC flow reads the same submodule path directly
(`librelane/*/config.yaml`), so RTL sim and PnR compile identical sources at a
commit pinned by git.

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
Targets: `default`, `debug`, `trace` — the same three tiers as above.

### Running a specific firmware test

`FW_TEST` selects which top level in `sw/tests` gets built in place of
`sw/src/main.c`; `sw/scripts/build_fw.sh --list` shows what is available
(`fibonnaci`, `gpio`, `stdlib_fmt`, `stdlib_str`, `uart_echo`, …).

```bash
FW_TEST=gpio_regs fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
```

`test_soc.py` keys off the same variable: most firmware only has to reach
`TEST_RESULT: PASS`, while `gpio` and `uart_echo` get a dedicated test that
drives the pads or the console. The tests that don't apply to the selected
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
full matrix and which legs are currently allowed to fail. The Debug Unit leg
(`debug_bring_up`) is commented out there for now.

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
is what `cpu_ss.sv`'s RV32E picorv32 configuration requires — a toolchain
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
make classic                          # config_slim.yaml, the current hardened build
make classic CONFIG=config_ace_hz.yaml  # the taped-out ACE slot build (Hazard3)
make classic CONFIG=config.yaml       # the full (non-lite) build
make classic-synth                    # synthesis only
```

Runs land in `librelane/classic/runs/<tag>/`.

## View the Design

```
make classic-openroad                 # takes the same CONFIG= as the build
make classic-klayout
```

The padring (`chip_top`) flow in `librelane/chip/` is separate:

```
make chip                             # SLOT=1x1|0p5x1|1x0p5|0p5x0p5
```

It saves its views to `final_chip/`. Only synthesis has been run; place-and-route
and signoff with the SRAM macros are untested.

## Verification and Simulation

We use [cocotb](https://www.cocotb.org/), a Python-based testbench environment, for the verification of the chip.
The underlying simulator is Icarus Verilog (https://github.com/steveicarus/iverilog).

The testbench is located in `cocotb/chip_top_tb.py`. To run the RTL simulation, run the following command:

```
make sim
```

To run the GL (gate-level) simulation, run the following command:

```
make sim-gl
```

> [!NOTE]
> You need to have the latest implementation of your design in the `final/` folder. After a run has completed without errors, the final views will be copied to `final/`.

In both cases, a waveform file will be generated under `cocotb/sim_build/chip_top.fst`.
You can view it using a waveform viewer, for example, [GTKWave](https://gtkwave.github.io/gtkwave/).

```
make sim-view
```

## Additional Requirements
- This flow requires at least python 3.12 (3.13 is the maximum version for fusesoc + cocotb)
- Verilator 5+ is required in PATH.
- A bare-metal RISC-V GCC in PATH, for the firmware build (see the toolchain
  note under "Run simulations"). `riscv64-unknown-elf-` by default, or set
  `CROSS` to whatever prefix yours uses. It must provide an `rv32emc`/`ilp32e`
  multilib. Only the top-level targets need it; lint and the peripheral
  block-level tests do not.

