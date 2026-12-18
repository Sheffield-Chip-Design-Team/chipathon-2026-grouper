# FPGA demo test plan: GrouperSoC on the Nexys 4 DDR

Run on the build PC with the board connected by USB. Record a result for each
test: pass, fail or n/a, with a note. Commands are given from the repo root;
`PORT` is the board's serial port.

## Preconditions

- Branch `fpga/qspi-raycaster`, submodules checked out, `fusesoc library add grouper_soc .` done.
- Vivado on `PATH`; Python with `pyserial`.
- **SW13 up** for sections B to the end, except the raycaster section, which needs it down.
- A terminal program at 115200 8N1 on `PORT`, for the interactive tests.

## A. Build

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-001 | Bitstream builds | `python fpga/fpga.py build` (full Vivado) | It finishes and prints WNS/WHS; `grouper_nexys4ddr_top.bit` and `_routed.dcp` are in `fpga/build/out/`. |
| FPGA-002 | Timing met | Open `impl_1/*_timing_summary_routed.rpt`. | WNS ≥ 0 and WHS ≥ 0. Write down WNS. |
| FPGA-003 | Resources | Open `impl_1/*_utilization_placed.rpt`. | Exactly 8 RAMB18 in the RAM, plus the 1 MMCM. Write down LUTs, FFs and DSPs. |
| FPGA-004 | Memory map written | Look for `grouper_nexys4ddr.mmi` and `grouper_nexys4ddr_brams.txt` in `impl_1/`, and the `write_mmi:` lines in the impl log. | 8 BRAMs are listed, each with a LOC, with lanes 0–3 in bank 0 and 0–3 in bank 1. |

## B. Bring-up

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-010 | Programs | `python fpga/fpga.py program` (Lab Edition is enough) | DONE LED lights. The display shows `--------`. |
| FPGA-011 | Boot ROM | In the terminal, press CPU_RESET. | `hi` appears. Pressing Enter echoes a newline. |
| FPGA-012 | Reset | Press CPU_RESET again, with and without a program running. | `hi` each time. |
| FPGA-013 | Load over the UART | `python fpga/fpga.py run fpga/demo/fpga_demo.bin --port PORT` | The load verifies, then the banner and menu appear. |
| FPGA-014 | Pads start as inputs | After reset, before loading: look at LD0–15 while flipping SW0–3. | LD0–3 follow SW0–3 (board-driven pads); the rest stay off. |

## C. Demo (menu keys)

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-020 | Chip info | Press `i`. | `ISA RV32` followed by `EMC`, plus any other letters `misa` reports. The clock reads 40 MHz and RAM 8 KiB. Uptime goes up between presses. The display shows `GrOUPEr`. |
| FPGA-021 | Benchmarks | Press `b`. | Four lines with cycles, instructions and CPI. The prime sieve gives `-> 564`. Write down the CPIs. |
| FPGA-022 | GPIO input gate | Press `s`, then flip SW0–3 and press the four buttons. | Each change prints a line, and the display shows buttons and switches as hex. LD16–19 don't exist, but button presses print. |
| FPGA-023 | RGB PWM | Press `l`. | LED16 and LED17 fade through colours at low brightness. The message scrolls on the display. LD9–14 flicker. |
| FPGA-024 | Accelerometer ID | Press `a`. | `ID ad 1d f2 (ADXL362)`. |
| FPGA-025 | Accelerometer data | In `a`, tilt the board. | Flat: z ≈ +1000 mg, x and y ≈ 0. On edge: x or y ≈ ±1000 mg. The RGB colour changes with tilt. LD4–7 flicker (SPI traffic). |
| FPGA-026 | Microphone | Press `m`, then speak or clap near the mic (marked M1). | The level bar and RGB rise with sound. In quiet, the ones count is about 64/128. If it stays flat, flip SW14 (L/R select) and try again. |
| FPGA-027 | UART interrupt | Press `u` and type. | Each key is echoed with a byte count that goes up. ESC returns to the menu. |
| FPGA-028 | Leaving demos | In `l`, `s`, `a` and `m`, press any key. | Back at the menu each time. LD15 (mic select) is off after `m`. |

## D. Baking RAM into the bitstream (full Vivado)

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-030 | Bake | `python fpga/fpga.py bake fpga/demo/fpga_demo.bin`, then `python fpga/fpga.py program --bit fpga/build/images/fpga_demo.bit` | It finishes in about a minute and the board reprograms. |
| FPGA-031 | Read-back | Press CPU_RESET, then read RAM with the boot ROM's `R` command and compare it with the image: `python -c "import serial,sys;sys.path.insert(0,'.');from hw.tb.tb_utils import bootloader as b;s=serial.Serial('PORT',115200,timeout=3);s.write(b.frame_read(b.RAM_BASE,64));d=s.read(256);i=open('fpga/demo/fpga_demo.bin','rb').read(256);print('MATCH' if d==i else 'DIFF', d[:16].hex(), i[:16].hex())"` | `MATCH`. If the bytes are swapped within each word, or in the wrong order, the lane order in `fpga/sw/fpga_mem.py` is wrong. |
| FPGA-032 | Start | `python fpga/fpga.py boot --port PORT`, then CPU_RESET. | The banner and menu appear. |
| FPGA-033 | Auto-boot | SW15 up, then CPU_RESET, with no PC software running. | The demo starts by itself: the display shows `GrOUPEr` and the terminal shows the banner. |
| FPGA-034 | updatemem | `python fpga/sw/preload.py fpga/demo/fpga_demo.bin --method updatemem` | Known to fail with updatemem 2025.2 ("Invalid memory type: RAMB18"); record whether that still holds. |
| FPGA-035 | Another image | Build `--test fibonnaci` (`fpga/sw/build_fpga_sw.sh`), load it with `fpga.py run` (or bake it and boot it). | The test prints its result line with no failures. |

## E. JTAG debug over the board's USB

Close Vivado's Hardware Manager first.

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-040 | Attach | `openocd -f fpga/openocd/nexys4ddr.cfg` with the demo running. | The TAP `0x13631093` is found, a RISC-V hart is examined (`XLEN=32`, misa with `E`), and the core halts. |
| FPGA-041 | Registers | `riscv64-unknown-elf-gdb -ex "target extended-remote :3333"`, then `info registers`. | x0–x15 and pc are shown; pc is in RAM (0x0000_0000–0x0000_1fff). |
| FPGA-042 | Step and resume | `stepi` a few times, then `continue`. | pc advances; the menu works again after `continue`. |
| FPGA-043 | System-bus read while running | In OpenOCD's telnet (`telnet localhost 4444`): `resume`, then `mdw 0x80004000 4` (GPIO_OUT, GPIO_IN, GPIO_OE, ALTSEL) while flipping SW0. | Values read with the core running. GPIO_IN bit 0 follows SW0 (IE is set by the demo). ALTSEL = `0xF0`. |
| FPGA-044 | System-bus write | `mww 0x80004000 0x200` with the core halted. | LD9 and LED16 red light (pad 9). |
| FPGA-045 | Breakpoint | In gdb: `hbreak *<address of demo_info>` (from `fpga/build/tree/sw/build/firmware.sym`), `continue`, press `i`. | The core stops at the breakpoint. |
| FPGA-046 | Load from GDB | `monitor reset halt`; `restore fpga/demo/fibonnaci.bin binary 0x40000000`; `set $pc=0`... or run the boot ROM's `B` instead. | The image runs and prints its result. |

## F. Self-checking firmware

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-050 | fibonnaci | Load `fpga/demo/fibonnaci.bin` (FPGA-013 or FPGA-035). | It prints the test result line with no failures. |
| FPGA-051 | stdlib_str | The same, with `fpga/demo/stdlib_str.bin`. | No failures. |

## Simulation evidence (cluster, before hardware)

`fpga/sim/test_nexys4ddr.py` (`--target=sim`) covers FPGA-011, 013, 020–025,
026 (wiring only), 027, 028 and 033. It uses models of the ADXL362 and the PDM mic,
and behavioural stand-ins for the Xilinx primitives. The RAMB18 stand-in is written
from UG473. The real BRAM behaviour, the MMI, updatemem and JTAG (section E) are
checked only on hardware.

## QSPI Pmod and raycaster

Tiny Tapeout QSPI Pmod in JA, SW13 and SW15 down, then CPU_RESET.

| ID | Test | Steps | Pass when |
|---|---|---|---|
| FPGA-060 | First run | `python fpga/fpga.py raycast --port PORT` | Prints `flash ID ef 40 18`, writes the textures to 100%, and a window shows the spinning cube. |
| FPGA-061 | PSRAM | Same run. | No "PSRAM NOT WORKING", and the window says `textures from PSRAM`. Faces are shaded. |
| FPGA-062 | Second run | Close the window and run it again. | `textures already in flash`; no writing, no CPU_RESET needed. |
| FPGA-063 | Serial link | Watch the window for a minute. | The link is at 2.5 Mbaud and the link error count stays near 0. Write down the frames/s. |
| FPGA-064 | Straight from flash | Press `f`, twice. | The window says `flash`: unshaded, slower, no wrong pixels. Then PSRAM again. Write down both frame rates. |
| FPGA-065 | Controls | Every key in the window, and BTNU/L/R/D. | Each does what the window says. |
