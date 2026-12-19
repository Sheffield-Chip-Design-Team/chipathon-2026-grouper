# GrouperSoC on the Arty A7-100T

origin/main's SoC (Hazard3, 8 KiB RAM, 1 KiB boot ROM, UART, GPIO mux, SPI master,
QSPI) runs on a Digilent Arty A7-100T. This directory holds everything that is
FPGA-specific. The SoC RTL is unchanged except one `ifdef` in `hw/rtl/cpu_ss.sv`
(see *JTAG debug*).

Status (2026-12-19, rerun on `origin/dev` 750ee57 at 10 and 20 MHz; board bring-up by hand,
nothing here is in CI): boots, UART echo and RX interrupt, QSPI flash read, SPI
master against a Raspberry Pi at 100 kHz, SPI slave with the Pi as host, JTAG debug and a 40-cycle
reset/bank-switch soak all pass. Findings and limits
are at the end.

## What is where

| File | Purpose |
| --- | --- |
| `arty_top.sv` | Board wrapper: clock, reset, pad map, flash clock (STARTUPE2) |
| `arty.xdc` | Pin constraints (all LVCMOS33) |
| `build.tcl` | Non-project Vivado build, run from `fpga/out` |
| `sram1024x8_ramb18.v` | SRAM macro as one block RAM (from `fpga/qspi-raycaster`), used instead of the generic model |
| `program.tcl` | Volatile JTAG programming (does not touch the flash) |
| `hazard3_bscane2_jtag_dtm.v` | JTAG DTM on the FPGA's own TAP (USER3/USER4) |
| `arty_hazard3.cfg` | OpenOCD config for that debug path |
| `pi/spi_slave_psram.c` | Raspberry Pi bit-bang SPI slave (APS6404L subset) |
| `scripts/run_fw.sh` | Reprogram, load an image over the UART, boot, print output |
| `scripts/soak.py` | Reset/bank-switch soak driver |
| `../sw/tests/test_arty_*.c` | Board tests: `flash`, `spi`, `spi_sweep`, `soak` |

## Build and run

Needs Vivado 2025.2 (`/tools/Xilinx/2025.2`). The CPU toolchain is Xilinx's
`riscv64-unknown-elf-gcc` (no other RISC-V compiler on this host).

```bash
source /tools/Xilinx/2025.2/Vivado/settings64.sh
mkdir -p fpga/out && cd fpga/out
vivado -mode batch -source ../build.tcl -log vivado.log     # ~3 min, writes arty_grouper.bit
cd ../..
export CROSS=/tools/Xilinx/2025.2/gnu/riscv/lin/bin/riscv64-unknown-elf-
sw/scripts/build_fw.sh --test arty_flash --link ram          # image: sw/build/firmware.bin
fpga/scripts/run_fw.sh sw/build/firmware.bin
```

Build facts: the SoC clock is 10 MHz (100 MHz x 8 / 80 from an MMCM), because
the bootloader and `SYS_CLK_HZ` assume 10 MHz and 19200 baud. Post-route timing
met with +78.8 ns WNS; about 4760 LUTs, 2780 flops and 4.5 block RAM tiles. Defines: `FPGA` (selects
the BUFGCE clock gate in `clk_gate.sv`) and `FPGA_BSCAN` (JTAG, below).

### Gotchas

- **Build-id.** Xilinx's gcc links a `.note.gnu.build-id` at address 0, so the
  CPU executes the note instead of code and the board is silent after `B`.
  `sw/scripts/build_fw.sh` now links with `-Wl,--build-id=none`.
- **Serial port.** The Arty UART is the FT2232's second interface. The `ttyUSB`
  number can change after programming and swap with other adapters, so the
  scripts use `/dev/serial/by-id/usb-Digilent_*-if01-port0`.
- **Reset.** The bank-switch register persists across a CPU-only reset, so a
  fresh load needs a clean reset: reprogram over JTAG (`run_fw.sh` does), or
  store 0 to `0x7ffffffc` (see *Soak*). `btn0` is wired as reset but the scripts
  do not use it.
- **hw_server vs OpenOCD.** Both want the same FTDI channel. Kill `hw_server`
  before starting OpenOCD, and stop OpenOCD before programming.

## Boot

1. Reset: CPU fetches `0x0000_0000`, the 71-word ROM (`sw/boot/boot.hex`, read
   with `$readmemh` at synthesis, so `fpga/out` must hold `boot.hex`; `build.tcl`
   copies it there).
2. The ROM bootloader prints `hi`, then serves `W` (write words), `R` (read
   words) and `B` (store 1 to `0x7fff_fffc`) over the UART at 19200 baud.
3. `sw/scripts/load_fw.py` writes the image through RAM's alias at
   `0x4000_0000`, reads it back to verify, then sends `B`.
4. `B` swaps RAM to address 0 and resets the CPU alone once the bus is idle; it
   restarts in the RAM image. Images are linked for address 0 (`--link ram`).

The on-board flash is not part of boot. Nothing here boots from flash.

## Pad map on the board

| SoC pad | Function | Arty |
| --- | --- | --- |
| 0-3 | GPIO | LEDs LD4-LD7 (out), switches SW0-3 (in) |
| 4-7 | SPI master SS/SCK/MOSI/MISO | ChipKit SPI header C1/F1/H1/G1 |
| 8 | QSPI SCK | flash CCLK via `STARTUPE2` (`USRCCLKO`) |
| 9 | QSPI CE0 (PSRAM) | unconnected |
| 10 | QSPI CE1 (NOR) | flash CS L13 |
| 11-14 | QSPI SIO0-3 | flash DQ0-3 (K17, K18, L14, M14) |
| 15 | SPI slave ATTN | ChipKit IO30 (R11) to Pi GPIO25 |
| UART | tx/rx | D10 / A9 (FTDI) |

SPI header pins are high-impedance until firmware enables the SPI alternate
function. DQ2/DQ3 have pull-ups in the XDC so flash WP#/HOLD# stay inactive in
single-bit mode.

## Tests run

### Flash probe (`sw/tests/test_arty_flash.c`)

Read-only, once per boot, about 11 short transactions: JEDEC (`0x9F`), status
(`0x05`), and 32 bytes of `0x03` reads from offset 0. `CTRL.FLASH_WRITE_EN` stays
clear, so the QSPI block passes only allow-listed read opcodes to the NOR target
and refuses everything else with `WRITE_BLOCKED`. REMS (`0x90`) is not on that
list. Register-mode commands move 4 bytes, first byte in bits 7:0. Result: JEDEC
`01 20 18 4d` (S25FL128S), SR1 `0x00`; the first 32 bytes are `0xFF`.

Quirk: the first transaction after switching pads to QSPI can return wrong data;
the test does a throwaway read first.

The PSRAM memory window (`0x8002_0000`) is not exercised: CE0 is unconnected on
this board.

### UART echo and RX interrupt

`test_uart_echo` (typed `test`, `world`, `exit`) and `test_uart_irq` (four bytes
through the trap handler) both pass. The interrupt test only waits 20 ms for the
bytes, so the host must send as soon as it sees `irq: send`.

### SPI master with a Raspberry Pi 3B

The Pi acts as the slave because origin/main has no SPI slave and the Pi's
`spidev` is master-only. `pi/spi_slave_psram.c` bit-bangs mode 0 over
`/dev/gpiomem` on CS=GPIO8, SCK=GPIO11, MOSI=GPIO10 (inputs) and MISO=GPIO9
(output), and emulates `0x02` write, `0x03` read, `0x0B` fast read; command-only
opcodes are ignored. Wiring is the Arty ChipKit SPI header (F1 SCK, H1 MOSI,
G1 MISO, C1 SS) plus ground.

```bash
# on the Pi
gcc -O3 -o spi_slave_psram spi_slave_psram.c
pinctrl set 8 ip pu; pinctrl set 11 ip pd
taskset -c 3 ./spi_slave_psram 120       # seconds; log is printed at the end
```

`pinctrl` moves the pins off SPI0; the program restores them on exit. The log
is printed at the end, because printing while polling makes the slave miss
edges.

| SCK | Result |
| --- | --- |
| 100 kHz | passes every run (write, read, fast read, 4-8 bytes) |
| 250 kHz - 2.5 MHz | unreliable: missing or shifted bytes, not monotonic in rate |

The sweep's 100 kHz step also fails in some runs. On 2026-12-18 a bitstream with
the previous SPI master RTL failed the same way as the new one, so this is the Pi
side, not an RTL change. The Pi reported under-voltage and throttling
(`vcgencmd get_throttled` = `0x50005`); check that before reading anything into a
sweep, and use a better supply. Other ideas: real-time priority (`sudo` works on
the Pi), a free core, or a hardware slave.

### SPI slave with the Pi as host

When firmware enables the slave's alternate functions (pads 0-3 and 15),
`arty_top.sv` connects the ChipKit SPI header to pads 0-3 instead of the SPI
master, and drives ATTN on R11 (Pi GPIO25). The Pi is the host on its hardware
SPI (`/dev/spidev0.0`) and waits on ATTN. Do not run `spi_host.py` against SPI
master firmware: both ends would drive the header.

```bash
sw/scripts/build_fw.sh --test arty_spi_slave --link ram
fpga/scripts/run_fw.sh sw/build/firmware.bin 60   # in one shell
python3 spi_host.py 5000                           # on the Pi, meanwhile
```

Each exchange writes 4 random bytes, waits for ATTN, reads their complement and
checks that ATTN drops. Result (2026-12-19, `origin/dev` 750ee57, 5000 exchanges
per rate): at 10 MHz, 100 kHz to 1 MHz are clean and 2 and 4 MHz fail; at
20 MHz, 100 kHz to 2 MHz are clean and 4 MHz fails. That matches the specified
limit of HCLK/10. ATTN never timed out or stuck.

### 20 MHz

`FPGA_CLK_DIV` sets the SoC clock (800 MHz / value; default 80 = 10 MHz). The ROM's
baud divisor is fixed, so at 20 MHz the bootloader talks at 38400.

```bash
mkdir -p /tmp/fpga20 && cp sw/boot/boot.hex /tmp/fpga20/ && cd /tmp/fpga20
FPGA_OUT=$PWD FPGA_CLK_DIV=40 vivado -mode batch -source <repo>/fpga/build.tcl
# firmware and loader, from <repo>
SYS_CLK_HZ=20000000 sw/scripts/build_fw.sh --test <name> --link ram --baud 38400
python3 sw/scripts/load_fw.py --baud 38400 ...
BAUD=38400 python3 fpga/scripts/soak.py 40 1 sw/build/firmware.bin
```

Result (2026-12-19, `origin/dev` 750ee57): timing met with +26.4 ns (+73.8 ns at
10 MHz). Flash read, UART echo, UART RX interrupt, SPI slave (above) and SPI
master at 100 kHz pass. The interrupt test waits a fixed 200000 cycles (10 ms
here), so the host must reply to `irq: send` at once. The soak and JTAG checks
were run at 10 MHz only. This says nothing about the ASIC, which was signed off
at 10 MHz. `test_irq_sources` and `test_spi_s_loop` were not run: they need the
SPI master looped to the slave, which this wrapper does not do.

### Block RAM SRAM

Each SRAM macro is one RAMB18 (`sram1024x8_ramb18.v`); the generic model mapped
to about 1000 LUTs of LUT RAM. Post-route WNS: +78.8 ns at 10 MHz, +30.0 ns at
20 MHz, +7.4 ns at 40 MHz (`FPGA_CLK_DIV=20`, built only, not run on the board).
The longest path at 40 MHz is inside the CPU frontend.

Rerun 2026-12-19: flash, UART echo and interrupt, SPI slave (same limits) pass at
10 and 20 MHz; soak 40/40 and JTAG pass at 10 MHz. The SPI master against the Pi's bit-bang slave is not reliable at 10 or 20 MHz,
so a single `SPI PI PASS` means little. In a 500-transfer stress run per rate
(25-200 kHz SCK), 1% to 75% of reads were wrong, depending on rate and Pi
settings. The Pi's slave stalled for up to 280 us mid-transfer and reported
both short and long transfers. A temporary monitor on the FPGA's SPI pins,
sampled at 100 MHz (Pi tuned: performance governor, `chrt -f 50`), saw no
transfer without 8, 96 or 104 SCK rises and no SCK pulse under 2 us. That puts
the clock errors at the Pi or on the wire to it. MOSI and MISO data were not
monitored. The Pi was reporting under-voltage.

### JTAG debug

The SoC's TAP and `jtag_*` pads are bypassed. With `FPGA_BSCAN`, `cpu_ss.sv`
instantiates `hazard3_bscane2_jtag_dtm`, which puts the standard DTMCS and DMI
registers on the Artix-7 USER3 and USER4 scan chains. The Arty's own USB-JTAG
therefore reaches the real debug module with no wiring. The debug module, system
bus access, triggers and resets are the real RTL; the TAP state machine, IDCODE
and pads are not exercised.

```bash
# OpenOCD 0.12 is not installed system-wide. This session extracted it from
# apt debs (apt-get download openocd libgpiod2t64 libhidapi-hidraw0 libjaylink0
# libcapstone4 libjim0.82t64; dpkg -x each into one directory) and ran it with
# LD_LIBRARY_PATH=<dir>/usr/lib/x86_64-linux-gnu.
openocd -s <dir>/usr/share/openocd/scripts -f fpga/arty_hazard3.cfg
```

FPGA JTAG IDCODE `0x13631093`, IR length 6, `dtmcs` `0x22`, `dmi` `0x23`.
Verified: halt, resume, register read/write, single-step, hardware breakpoint,
memory read/write through system bus access, `load_image` to RAM, and booting a
loaded image by storing 1 to `0x7ffffffc`.

`arty_hazard3.cfg` sets `riscv set_mem_access sysbus`. Without it OpenOCD wrote
the bank-switch store through the program buffer; the hart then reset itself
mid-command and the debug module stayed busy until OpenOCD reconnected. Whether
that busy state is intended Hazard3 behaviour is not investigated.

On the ASIC the ROM is a mask ROM, so JTAG is the recovery path: it can load RAM
and throw the bank switch without the bootloader. That path depends on the real
TAP and pads, which this build does not test.

### Reset / bank-switch soak (`sw/tests/test_arty_soak.c`, `scripts/soak.py`)

Per cycle: store 0 to `0x7ffffffc` over JTAG (resets the CPU into the ROM
bootloader), load and verify the image over the UART, boot it, run 0.3-1.5 s
at random (so resets often land mid-print), reset again. The payload prints
`SOAK n checksum` lines; the host checks every checksum against a golden value
and that counters start at 0 and run in sequence.

```bash
openocd ... -f fpga/arty_hazard3.cfg &      # tcl port 6666; then send `resume`
python3 fpga/scripts/soak.py 40 1 sw/build/firmware.bin
```

Result: 40/40 cycles clean (45-166 lines per boot). This covers CPU-only resets
and the bank-switch register in both directions. It does not cover a whole-chip
reset or long runs.

## What the FPGA cannot tell us

ASIC timing, power and area; pad behaviour (drive strength, slew, pulls,
Schmitt thresholds); the hardened SRAM macros (the FPGA uses the behavioural
model); post-synthesis problems; the real TAP and `jtag_*` pads.

## Possible next experiments

QSPI quad-mode reads; SPI master edge cases (mode 3, transfers longer than the
4-byte FIFO, underrun); a faster Pi slave; the real TAP on a Pmod; longer
soaks; GPIO and alternate-function checks on every pad.
