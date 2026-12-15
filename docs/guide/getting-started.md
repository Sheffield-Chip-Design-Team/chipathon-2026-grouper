---
title: "Getting started"
---

## Requirements

- Python 3.12 or 3.13.
- Verilator 5 or later. Icarus is needed for gate-level simulation.
- A bare-metal RISC-V GCC with `rv32emc`/`ilp32e` support, for top-level simulations only. Default prefix
  `riscv64-unknown-elf-`; override with `CROSS`.
- Branch `hz/ace-8k` for the Hazard3 build these pages describe.

## Set up

```bash
python3.12 -m venv .env && source .env/bin/activate
pip install -e .
make fusesoc-setup        # submodules (ip/hazard3, ip/gf180mcu_ocd_ip_sram, ...) + fusesoc library
```

## Run something

| Command | What it does | Needs GCC |
| --- | --- | --- |
| `make lint` | Elaborates the whole SoC | no |
| `make test-block BLOCK=uart` | One peripheral testbench (`uart`, `uart_pyuvm`, `gpio`, `qspi`, `spi_m`) | no |
| `make tb-top` | SystemVerilog top level; ends at `Bye!` | yes |
| `make sim-soc FW_TEST=gpio_regs` | cocotb top level running a program from `sw/tests` | yes |
| `fusesoc run --no-export --target=hazard3 sharc:soc_ip:grouper_soc_directed` | Real UART boot, then halt and inspect the CPU over JTAG | yes |

`sw/scripts/build_fw.sh --list` shows the available programs. Each runs in the 8 KiB RAM. Code, data and stack share
it, so a test gets about 1 KiB of its own once the library and harness are counted (see `CLAUDE.md`).

## On the cluster

There are no simulators on the workstations, so the regressions run as cluster jobs:

| Script | Runs |
| --- | --- |
| `hw/tb/run_matrix_job.sh` | the CI legs of `.github/sim-ci-targets.yaml` in parallel (`LEGS=`, `ALSO=`, `JOBS=`); prints a pass/fail table |
| `hw/tb/top/boot_gl_job.sh` | the firmware boot on RTL, streaming the simulation log (`hqlog -f` to watch) |
| `hw/pd/gl/gls_job.sh` | gate-level simulation of a netlist |

Set `WAVE_WINDOW=1` on a top-level run to log the cycles around each bank switch as `WAVE_WINDOW_JSON` lines. The
waveforms in these pages come from such lines (`docs/tools/wave_svg.py`).

## Documentation

```bash
make docs-check           # traceability, links and waveforms are up to date
python3 docs/tools/trace.py   # regenerate "Verified by" columns and the matrix
quarto preview docs       # live site
```
