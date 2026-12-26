# Trying TRACE32 and the bench tools on the Nexys A7-100T (Nexys 4 DDR)

The `trace32` build stands in for the die: 10 MHz, the boot ROM image that is in the layout, and the SoC's own
`jtag_*` pins and reset on Pmod header **JB**. The other build (`nexys4ddr`) reaches the debug module through the
FPGA's TAP, which a CombiProbe cannot use. The RTL is the chip's; only the wrapper, clock and memories differ.

**Status:** lint and simulation pass. The bitstream has not been built and nothing here has run on a board or with
TRACE32 yet. `fpga/prebuilt/` is the 40 MHz build: it does not work for this.

## Build and program

Full Vivado for the first command, Lab Edition for the second:

```bash
python fpga/fpga.py build --trace32
python fpga/fpga.py program --trace32
```

Check that WNS and WHS are both positive before using the bitstream, and that Vivado reports no unmatched constraint
in `constr/nexys4ddr_trace32_timing.xdc`. Setup: **SW13 up, SW12 and SW15 down, nothing in JA**. Press CPU_RESET;
a terminal at 19231 baud shows `hi`.

## Wiring

Looking into JB, pin 1 is marked on the board: 1-6 is the top row, 7-12 the bottom.

| JB pin | FPGA | Signal | MIPI20T / MIPI10 pin |
| --- | --- | --- | --- |
| 1 | D14 | TMS | 2 |
| 2 | F16 | TDI | 8 |
| 3 | G16 | TDO | 6 |
| 4 | H14 | RESET- (`rst_n`) | 10 |
| 10 | H16 | TCK | 4 |
| 5, 11 | GND | GND | 3, 5, 9: wire at least two |
| 6 or 12 | 3.3 V | VREF-DEBUG | 1 |

- Wire the board to a MIPI10 or MIPI20T header with short leads (under 10 cm), TCK next to a ground.
- VREF is a sense input. Never feed the board from the probe, or JB from another supply.
- Power order, from Lauterbach's manual: board off, probe unplugged; PowerDebug on; start TRACE32; plug the probe in;
  board on; program the FPGA. To finish: board off, unplug the probe, close TRACE32, PowerDebug off.
- On the FPGA board, JB pins float until the bitstream is loaded. Attach only after CPU_RESET has printed `hi`.

## TRACE32, in this order

Run the first pass one line at a time (`PSTEP`), with `AREA.view` open, and write down what each step gives.

| Step | Do | Expect |
| --- | --- | --- |
| T1 | `SYStem.CPU *` | `RP-HAZARD3` is there (R.2026.09). Start with `RV32`; repeat T2 to T6 with `RP-HAZARD3` and note any difference |
| T2 | `PSTEP first_contact.cmm` | One TAP, IR 5, IDCODE `0x00000067`; ROM `40001197 80018193 40002117 fe810113`; both RAM words read back; pc below `0x400`, sp `0x40001ff0`; misa `0x40801014`, mvendorid 0 |
| T3 | Register window in T2 | What x16-x31 show. The core has x0-x15 only |
| T4 | `DO grouper.cmm UP` | Stopped at 0, UART silent until `Go`, then `hi` |
| T5 | `DO grouper.cmm SRST` | Stopped in the bootloader, no error. On a scope, JB4 goes low for 50 ms, then back to 3.3 V. The script then waits 1 s, for the die's reset supervisor; this board has none |
| T6 | `DO mem_test.cmm` | Both banks pass; `hi` still comes after CPU_RESET |
| T7 | `DO load_ram.cmm <first_light.elf>`, `Go` | pc 0, then `UP` on the UART |
| T8 | In T7: `Break.Set loop`, `Go`, `Step`, `Break.Delete`, `Go` | Stops at `loop`; LD0-LD15 then toggle and the UART echoes |
| T9 | `Data.Set SB:0x7ffffffc %Long 0x0` | `hi`: the bootloader is back |
| T10 | `Data.dump ED:0x80004000` while running | Follows SW0-SW3 without stopping the hart |
| T11 | T2 again at 1, 2 and 5 MHz TCK | The highest rate without an error. Stay at 1 MHz on the die |

`sw/bringup/build.sh <folder>` builds `first_light.elf`. If a step fails, keep the `AREA` and `SYStem.state` windows and
the `.cmm` line, and fix the script here before it goes near a die.

## The bench tools

`run_bench.py`, `mem_check.py` and `load_fw.py` run as they will on the die (10 MHz, 19231 baud). Fixture A is SW13 up
and SW0-SW3 down; for fixture B put SW12 up as well. `irq_sources` asks for pad 17: press BTNL.
For fixtures C and D see [the QSPI PMOD](#the-qspi-pmod). Do not run
`sweep.py`: it is for a supply and a clock generator, which this board does not take.

`soak.py` needs OpenOCD, so an FT2232H on JB in place of the CombiProbe.

### The QSPI PMOD

The [PMOD](https://github.com/mole99/qspi-pmod) plugs straight into either header, pin 1 to pin 1. **Board off to move it.**

| Fixture | Header | Switches | Suites |
| --- | --- | --- | --- |
| C: SPI master, pads 4–7 | **JC** | SW10 up, SW13 up, SW11, SW12 and SW15 down | `spim` |
| D: QSPI, pads 8–14 | **JA** | SW13, SW12 and SW15 down | `qspi`, `pmod` |

- On JC only PSRAM A is ever selected; the flash and PSRAM B stay off.
- Switching the board off between D and C matters: the QSPI tests leave the PSRAM in a mode the SPI master cannot use.
- `spim` is the SPI master's first real memory. If it fails, put a scope on JC4 (SCK), JC9 (select) and JC3 (MISO), and
  note whether the first bytes or all of them are wrong.
- Read the flash ID (BU-711) ten times with a reset before each, and note whether the first read is ever wrong.

### SPI slave with a Raspberry Pi

BU-837: SW13 and SW11 up, SW12 down, nothing else in JA. Load it with
`run_bench.py --port … --fixture A --hand spi_s_host`, wait for
`SPI SLAVE READY`, then run `sw/bringup/spi_host.py` on the Pi. Both sides are 3.3 V. Wire with both off, through
330 Ω in each signal, and switch the Pi on last and off first.

| JA pin | Signal | Pi pin |
| --- | --- | --- |
| 2 | SS | 24 (CE0) |
| 3 | SCK | 23 |
| 7 | MOSI | 19 |
| 8 | MISO | 21 |
| 4 | ATTN | 22 (GPIO25) |
| 5 | GND | 25 |

**Firmware built on the Vivado PC.** The compiler that comes with Vivado works
(`CROSS=<Vivado>/gnu/riscv/lin/bin/riscv64-unknown-elf-`). It adds a note at address 0 that used to stop the chip
from starting; the build scripts now turn that off.

## In simulation

```bash
export FUSESOC_REPO_ROOT=$PWD PYTHONPATH=$PWD HZ_BIT_NS=52000
fusesoc run --no-export --target=trace32_lint sharc:fpga:grouper_nexys4ddr
COCOTB_TEST_FILTER='first_|jtag_load|rst_|openocd|gdb' \
  fusesoc run --no-export --target=trace32_sim sharc:fpga:grouper_nexys4ddr
FW_TEST=spi_s_loop fusesoc run --no-export --target=trace32_fw sharc:fpga:grouper_nexys4ddr
```

The filter leaves out `guide_rw`, a 32 KB UART transfer that takes hours at 19231 baud. `trace32_sim` runs the chip's own `test_bringup.py` through JB, and `sim/test_trace32_jtag.py`, which replays what
TRACE32's manual says it sends. `trace32_fw` runs one
firmware test on fixture A, B or C (`FW_TEST=spi_m` for the PMOD in JC). The JTAG tests found one fault: `SYStem.Up` with `ResetMode SRST` cannot stop this chip, because
`rst_n` also resets the debug module, so `grouper.cmm SRST` pulses the pin and connects again.

## What it does not show

Silicon timing, pad drive and pulls, supply current, or the SRAM macros.
