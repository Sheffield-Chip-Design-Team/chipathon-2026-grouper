# Getting started

## Requirements

- Python 3.12 or 3.13
- Verilator 5 or later
- A bare-metal RISC-V GCC with `rv32emc`/`ilp32e` support (top-level simulations only). Default prefix `riscv64-unknown-elf-`; override with `CROSS`.

## Set up

```bash
python3.12 -m venv .env && source .env/bin/activate
pip install -e .
make fusesoc-setup
```

## Run something

| Command | What it does | Needs GCC |
|---|---|---|
| `make lint` | Elaborates the whole SoC | no |
| `make test-block BLOCK=uart` | One peripheral testbench (`uart`, `uart_pyuvm`, `gpio`, `qspi`, `spi_m`, `spi_s`) | no |
| `make tb-top` | SystemVerilog top level; ends at `Bye!` | yes |
| `make sim-soc FW_TEST=gpio_regs` | cocotb top level running a program from `sw/tests` | yes |
| `make sim-soc SIM_TARGET=lite` | The same on the reduced build | yes |

`sw/scripts/build_fw.sh --list` shows the available programs.
