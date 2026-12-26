# GrouperSoC on the Nexys 4 DDR (Nexys A7-100T)

The GrouperSoC RTL of the QSPI tapeout build (PR #74: Hazard3 RV32EMC, 8 KiB RAM, UART, GPIO, SPI master,
QSPI) on a Digilent Nexys 4 DDR / Nexys A7-100T. The board demo needs no extra hardware:
one micro-USB cable carries programming, the UART console and RISC-V debug, and
the demo uses the board's own switches, buttons, LEDs, RGB LEDs, 7-segment
display, accelerometer and microphone. The [SHaRC cube raycaster](#the-sharc-cube-raycaster)
also needs a Tiny Tapeout QSPI Pmod. The build before the QSPI changes is tag `fpga-nexys4ddr-v1`.

Everything for the FPGA build lives in this folder. **On Windows with Vivado Lab
Edition, start at [Quick start on Windows](#quick-start-on-windows-vivado-lab-edition).** The only change elsewhere is
an `ifdef FPGA_BSCAN_DTM` branch in `hw/rtl/cpu_ss.sv`, which routes JTAG debug
through the FPGA's own TAP. The silicon build never defines it.

| | Silicon | This FPGA build |
|---|---|---|
| Clock | 10 MHz | 40 MHz (MMCM from the 100 MHz oscillator) |
| Boot ROM | `sw/boot/` bootloader, 19200 baud | the same bootloader rebuilt for 40 MHz, 115200 baud (`fpga/boot/`) |
| RAM | 8 × 1024×8 SRAM macros | 8 × RAMB18E1, one per macro (`rtl/sram1024x8_ramb18.v`) |
| JTAG | `jtag_*` pads | USB-JTAG through BSCANE2 (USER3/USER4) |
| Clock gate | GF180 ICG | BUFGCE (`hw/rtl/common/clk_gate.sv`, existing `FPGA` branch) |

## Board wiring

The wrapper (`rtl/grouper_nexys4ddr_top.sv`) stands in for the board the chip
would sit on.
- A pad's value is the SoC's output when its OE bit is set, and what the board
  drives otherwise.
- The core sees a pad only while its `GPIO_IE` bit is set, as on silicon.
- **LD0–15 always show pads 0–15**, so the LEDs are a logic-analyser view of the
  chip's pins.

| Pad | Function | Board |
|---|---|---|
| 0–3 | GPIO in | SW0–3 |
| 4 | SPI master SS | ADXL362 CSN |
| 5, 6, 7 | SPI master SCK, MOSI, MISO | shared by the ADXL362, the 7-segment display and the microphone |
| 8 | GPIO out: display CS#, active low | 7-segment display device (`rtl/spi_7seg.sv`) |
| 9–11 | GPIO out | LED16 R, G, B |
| 12–14 | GPIO out | LED17 R, G, B |
| 15 | GPIO out: microphone select | SCK becomes M_CLK and MISO comes from M_DATA |
| 16–19 | GPIO in | BTNU, BTNL, BTNR, BTND |

Pads 8–14 are also the SoC's QSPI. **SW13 chooses what they reach:**
- **SW13 down:** the QSPI Pmod in header **JA** (pad 8 SCK, 9 PSRAM A select, 10 flash select,
  11–14 SIO0–3). The display, RGB LEDs and microphone are off. The Pmod's second PSRAM is never selected.
- **SW13 up:** the display, RGB LEDs and microphone, as in the table. `fpga_demo.bin` needs this.

Set SW13 before pressing CPU_RESET.

**Other controls**
- **CPU_RESET** (the red button) resets the SoC.
- **SW12 up** connects the SPI master (pads 4–7) to the SPI slave (pads 0–3) inside the FPGA, for the `spi_s_loop` test.
  The accelerometer and microphone are off while it is up. The slave's attention output (pad 15) shows on LD15.
- **SW11 up**, with SW13 up and SW12 down, brings the SPI slave out on header JA for an external host
  ([TRACE32.md](TRACE32.md#spi-slave-with-a-raspberry-pi)). Take the QSPI Pmod out first.
- **SW10 up**, with SW12 down, in the `trace32` build only: the SPI master (pads 4–7) leaves the accelerometer and reaches
  the QSPI Pmod's PSRAM in header **JC** ([TRACE32.md](TRACE32.md#the-qspi-pmod)).
- **SW15** auto-boots a preloaded RAM image (see below).
- **SW14** sets the microphone's L/R select. Try the other position if the level
  meter stays flat.

**The SPI bus**
- The accelerometer is selected only while SS is low, display CS# is high and the
  mic is not selected. Display and mic traffic, which also pull SS low, never reach
  it.
- **Display frames:** 32 bits give 8 hex digits; 64 bits give 8 raw segment bytes
  (`{dp,g,f,e,d,c,b,a}`). In both, the first digit sent is the leftmost.

## Quick start on Windows (Vivado Lab Edition)

Everything here runs from Python through `fpga/fpga.py`. You don't need bash, make,
full Vivado or a RISC-V toolchain. A bitstream with **empty RAM** is committed in
`fpga/prebuilt/`. You program it once and then load whatever program you like over
the UART, the same way the real chip is loaded.

**You need**
- **Vivado Lab Edition**, with its cable drivers (the installer offers them). Anything
  recent is fine. The committed bitstream was built with 2025.2.
- **Python 3.10 or later** (python.org; tick "Add to PATH") and **Git for Windows**.
- The Nexys 4 DDR on its micro-USB **PROG/UART** port, power switch on.

**One-time setup** (PowerShell or cmd):
```bat
git clone -b fpga/qspi-raycaster https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper.git
cd chipathon-2026-grouper
python -m venv .venv
.venv\Scripts\activate
pip install -r fpga\requirements.txt
```
Programming and loading don't need the submodules. Add `--recursive` to the clone only
if you will build the bitstream yourself.

**Every session** (after `.venv\Scripts\activate`):

1. **Find the board's serial port.** The UART is usually the higher-numbered of the
   board's two COM ports.
   ```bat
   python fpga\fpga.py ports
   ```
2. **Program the FPGA** with the empty-RAM bitstream. Do this after every power-up,
   because the FPGA forgets its configuration when the power goes off.
   ```bat
   python fpga\fpga.py program
   ```
   This finds `vivado_lab` under `C:\AMDDesignTools\` or `C:\Xilinx\`. Otherwise pass
   `--vivado-bin "C:\...\Vivado_Lab\bin"` or set `VIVADO_BIN`. You should see the
   DONE LED light and the 7-segment display show `--------`.
3. **Load and run your program**:
   ```bat
   python fpga\fpga.py run path\to\my_prog.bin --port COM5
   ```
   - It waits for the boot ROM, writes the program into RAM, reads it back to verify,
     boots it and then shows what it prints. Press Ctrl-C to stop watching; the
     program keeps running.
   - If it reports "no response from the bootloader", press the red **CPU_RESET**
     button and try again.
   - Try it first with the demo: `python fpga\fpga.py run fpga\demo\fpga_demo.bin --port COM5`.
4. **Switch to another program:** press **CPU_RESET**, which returns to the boot ROM,
   then repeat step 3 with the other `.bin`. You don't need to program the FPGA again.
   - `python fpga\fpga.py boot --port COM5` (then CPU_RESET) re-runs whatever program
     is still in RAM.
   - So does **SW15 up + CPU_RESET**, with no PC involved.

Any terminal program (PuTTY, Tera Term) at **115200 8N1** on the same port works for
talking to the running program. Close it before using `fpga.py run`, because only one
program can hold the port.

### What a program has to be

A raw `.bin` **linked for RAM** (`sw/boot/ram.ld`), built for RV32EMC (`-march=rv32emc
-mabi=ilp32e`), and built for **40 MHz and 115200 baud**. Code, data and stack all share
the 8 KiB RAM.

`fpga/sw/build_fpga_sw.sh --test NAME` builds any `sw/tests/NAME` that way into
`fpga/demo/NAME.bin`. It needs bash and `riscv64-unknown-elf-gcc`, so run it on Linux
or WSL and copy the `.bin` across. Ready-made images are in `fpga/demo/`:
- `fpga_demo.bin`, the interactive board demo described below;
- `fibonnaci.bin` and `stdlib_str.bin`, self-checking tests.

### All commands

| Command | Needs | Does |
|---|---|---|
| `fpga.py ports` | pyserial | Lists the serial ports and marks the Nexys. |
| `fpga.py program [--bit F]` | Lab Edition | Programs the FPGA: your own build in `fpga/build/out/` if there is one, otherwise `fpga/prebuilt/`. |
| `fpga.py run IMG.bin --port P` | pyserial | Loads over the UART, verifies, boots and shows the output. `--no-boot` loads only. |
| `fpga.py boot --port P` | pyserial | Waits for the boot ROM's `hi` (press CPU_RESET) and boots what is in RAM. |
| `fpga.py raycast --port P` | pyserial, QSPI Pmod | Runs the [SHaRC cube raycaster](#the-sharc-cube-raycaster). |
| `fpga.py build` | full Vivado | Builds the bitstream into `fpga/build/out/`. |
| `fpga.py bake IMG.bin` | full Vivado | Writes a program into a copy of the bitstream (`fpga/build/images/IMG.bit`), so it is in RAM straight after programming. |

## Lauterbach TRACE32 and the bench tools

`fpga.py build --trace32` makes a second bitstream that stands in for the die: 10 MHz, the chip's boot ROM, and the
SoC's own JTAG pins on header JB for a CombiProbe. See [TRACE32.md](TRACE32.md).

## Building the bitstream (full Vivado)

Lab Edition cannot do this. Use a machine with full Vivado: 2025.2 was used on the
Linux build PC.
```bash
git clone --recursive -b fpga/qspi-raycaster <repo> && cd <repo>
python3 -m venv .venv && . .venv/bin/activate     # Windows: .venv\Scripts\activate
pip install -r fpga/requirements.txt
python fpga/fpga.py build                         # about 5 minutes
```
- The script finds Vivado on `PATH` or under `/tools/Xilinx`, `C:\AMDDesignTools` or
  `C:\Xilinx`, so there's no need to source `settings64` first.
- FuseSoC writes the Vivado project, and the script then runs Vivado itself, so no
  `make` is needed.
- The results land in `fpga/build/out/`: the `.bit`, the routed checkpoint that `bake`
  needs, the memory map, and the timing and utilisation reports. The script prints
  WNS and WHS at the end. The committed build has WNS +0.393 ns and WHS +0.088 ns at
  40 MHz; the tight paths are the QSPI Pmod's, constrained in `constr/nexys4ddr_timing.xdc`.
- To update the committed bitstream, copy the `.bit`, `.mmi`, `_brams.txt` and the two
  `.rpt` files into `fpga/prebuilt/` and commit them.

You can also work in the Vivado GUI. Run `fusesoc run --no-export --target=nexys4ddr
--setup sharc:fpga:grouper_nexys4ddr`, then open the `.xpr` in
`build/sharc_fpga_grouper_nexys4ddr_0.1.0/nexys4ddr-vivado/`.

## Baking a program into the bitstream (full Vivado)

```bash
python fpga/fpga.py bake fpga/demo/fpga_demo.bin       # about a minute
python fpga/fpga.py program --bit fpga/build/images/fpga_demo.bit
```
- The program sits in RAM straight after programming, so no UART load is needed.
  Start it with SW15 up + CPU_RESET, or with `fpga.py boot`.
- `bake` opens the routed checkpoint from your own `build`, sets the eight RAM block
  RAMs' INIT values (`sw/fpga_mem.py`) and re-runs only `write_bitstream`.
- It needs the checkpoint, which is not committed, so `bake` only works after a
  `build` on the same machine.
- The quicker `updatemem` route (`sw/preload.py --method updatemem`) does not work
  yet: updatemem 2025.2 rejects the RAMB18 entries in the `.mmi`.
- The resulting `.bit` can be copied to the Windows machine and programmed there with
  `fpga.py program --bit`.

## The SHaRC cube raycaster

A textured cube with the SHaRC mark, spinning in a raycast room, drawn by the Hazard3 core. The
textures are in the QSPI Pmod's flash and the picture appears in a window on the PC.

1. Plug the Tiny Tapeout QSPI Pmod into **JA** (the top row of the Pmod is the row with pin 1), with
   **SW13 and SW15 down**.
2. `python fpga\fpga.py program`
3. `python fpga\fpga.py raycast --port COM5`

The first run **erases the first 192 KiB of the Pmod's flash** and writes the textures. Later runs find
them there and skip that. If asked, press CPU_RESET.

| Key | | Key | |
|---|---|---|---|
| `+` `-` | spin (also BTNR, BTNL) | `p` | pause |
| `[` `]` | zoom (also BTND, BTNU) | `c` | camera on or off |
| `a` | tumble | `f` | textures from PSRAM or straight from flash |

**Run on the board on 2026-12-18:** nearly 12 frames/s, with textures from both the PSRAM and the flash.

**How it works**
- `sw/flash_writer.c` runs first. It writes the flash if needed, tests the PSRAM and fills it with the
  textures in eight shades. Then `sw/raycaster.c` is loaded and draws from the PSRAM through the QSPI
  memory window. If the PSRAM does not work, it draws from flash, without shading.
- The picture is 160 × 120 in 256 colours. A frame (19 KB) does not fit in the 8 KiB RAM, so it is drawn
  and sent a row at a time, and pixels that did not change are skipped.
- The UART runs at 2.5 Mbaud, or slower if a link test fails at that rate.
- `sw/make_assets.py` builds the texture pack. The mark is the team's own `sharc-mark.svg`.

| Memory | Holds | Used |
|---|---|---|
| SoC RAM, 8 KiB | program 5.9 KiB, buffers 1.5 KiB, the rest stack | nearly all |
| Pmod flash, 16 MiB (the SoC's window reaches 4) | texture pack | 140 KiB |
| Pmod PSRAM A, 8 MiB | textures in eight shades, last frame | 1.1 MiB |

## Running the demo

Put **SW13 up** and press CPU_RESET. Program the FPGA and load `fpga/demo/fpga_demo.bin` (steps 2 and 3 above). Before the
load, CPU_RESET prints `hi`: that is the silicon bootloader. The demo's menu:

| Key | Demo |
|---|---|
| `i` | Chip info: `misa` decoded (RV32EMC…), `marchid`/`mimpid`, clock, uptime. The display shows "GrOUPEr". |
| `b` | Benchmarks: CRC32, a prime sieve, MUL and DIV, with cycle, instruction and CPI counts from `mcycle`/`minstret`. |
| `l` | Light show: RGB colour fades (software PWM) and a scrolling message. |
| `s` | Buttons and SW0–3, reported as events and shown on the display. |
| `a` | Accelerometer: checks the ADXL362's ID and shows live X/Y/Z in mg. The display shows X and Y in hex, and the RGB LEDs follow the tilt. |
| `m` | Microphone level meter, with the SPI master sampling the PDM stream. Shown on the display bar and the RGB LEDs. |
| `u` | Interrupt echo: every key arrives through the UART RX interrupt. ESC stops. |

Any key leaves a demo, except in `u`, where ESC does.

## Debugging over JTAG

```bash
openocd -f fpga/openocd/nexys4ddr.cfg               # attaches and halts the core
riscv64-unknown-elf-gdb -ex "target extended-remote :3333"
```

- **Linux:** add the Digilent udev rules, or run OpenOCD as root.
- **Windows:** OpenOCD needs the WinUSB driver on the FTDI's interface 0 (install
  it with Zadig). Vivado's Hardware Manager needs the original driver back to
  program the board.
- Only one of OpenOCD and Vivado's Hardware Manager can hold the cable at a time.

`TEST_PLAN.md` lists the debug checks: halt, step, registers, system-bus reads
while running, loading from GDB.

## Rebuilding the firmware

```bash
fpga/sw/build_fpga_sw.sh [--test NAME ...]   # needs riscv64-unknown-elf-gcc (rv32emc)
```

The script copies `sw/` to `fpga/build/tree/`, sets `SYS_CLK_HZ` to 40 MHz in the
copy, and runs the copy's own build scripts. It writes `boot/` (the ROM; this needs
a bitstream rebuild) and `demo/` (RAM images, `.bin` and `.mem`). The repo's `sw/`
is left as it is.

## Checks without Vivado

On the cluster, with Verilator and cocotb:

```bash
fusesoc run --no-export --target=lint sharc:fpga:grouper_nexys4ddr
PYTHONPATH=$PWD fusesoc run --no-export --target=sim sharc:fpga:grouper_nexys4ddr
```

`sim/test_nexys4ddr.py` boots the 40 MHz ROM, loads the demo over the UART, and
runs the menu; it also runs both raycaster programs and compares the picture with a native build of
the drawing code (`sim/rc_native.c`; the test's docstring says how to prepare it). It uses models of
the ADXL362, the microphone and the QSPI Pmod, and
`sim/xilinx_stubs.v` stands in for the Xilinx primitives.
`python fpga/sim/test_rc_view.py` checks the PC side against a fake board, with no simulator.

## Keeping in step with the SoC

`grouper_nexys4ddr.core` repeats the file list of `grouper_soc.core`'s `rtl`
fileset. If a file is added to or removed from the SoC, change it here too.
