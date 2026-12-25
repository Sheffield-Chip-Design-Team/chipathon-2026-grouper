---
title: "Bring-up test plan"
---

The numbered tests for a GrouperSoC die, in the order to run them, with what to measure and what counts as a pass.
[Bench bring-up](bring-up.md) explains each step and what to suspect when one fails; this page is the checklist and
the record. [Lauterbach TRACE32](lauterbach.md) covers the JTAG steps on the PowerDebug.

Each stage needs only the stages before it. Stop at the first failure and use the
[failure table](bring-up.md#when-a-step-fails). Record every result, including passes: the numbers from a good die
are what a marginal one is compared with.

## Before the die arrives

| Item | Check |
| --- | --- |
| Which layout | Ask the organisers which A12 version is in the fabricated chip 8 (`SSCS_2026_08`): `ace_hz_rh4c` or `ace_hz_em_signoff7`. Firmware and the board are the same for both. |
| Package and bond-out | See [Ask the organisers first](#ask-the-organisers-first). Chip 8 also carries A52, A53, B05 and D10. |
| Supplies | A12 has one supply pad pair. `A12_VDD` feeds both the core and the pad ring's rails for our 30 pads, so there is one 3.3 V rail and no sequencing. `A12_VSS` is joined in metal to the ground pads of the other four designs: ground them all. Their supply pads are separate from ours; ask the organisers whether the other designs may stay unpowered while A12 runs. |
| Host | `pip install -e .` in the repo's Python environment (for `pyserial`), the RISC-V GCC on `PATH` with `CROSS` set, OpenOCD or TRACE32. |
| Rehearsal | Run the `bringup` simulation target and the scripts' `--help`. Build every suite once: `sw/bringup/run_bench.py --list`. |

## Hardware to prepare

What is needed, and why. The FPGA builds exist; the test board does not.

| Item | Needed? | Why |
| --- | --- | --- |
| Test board (PCB) for the die | **Yes** | The chip has no clock, regulator, reset or connectors of its own. Its design waits on how the dies are delivered (below). |
| Lab equipment | **Yes** | Table below. |
| JTAG probe | **Yes** | The Lauterbach set is enough. Keep an FT2232H module (a few pounds) as well: OpenOCD is the debugger this chip has been simulated against, TRACE32 is not. |
| FPGA board running the same RTL | Not required, recommended | A known-good "chip" before silicon, and later the way to tell a board or host fault from a silicon fault. The team already has [two builds](#fpga-rehearsal), both run on hardware. |

### FPGA rehearsal

Two builds run this SoC on an Artix-7 100T. Both are on branches, not on `main`; each has a `fpga/README.md`.

| | Nexys 4 DDR / Nexys A7-100T | Arty A7-100T |
| --- | --- | --- |
| Branch | `fpga/irq-spis` (newest), `fpga/qspi-raycaster` | `timn/arty-fpga-emulation` |
| SoC RTL against `main` | An earlier SPI slave; otherwise the same apart from the debug `ifdef` | The same, apart from the debug `ifdef` |
| Clock and ROM | 40 MHz, bootloader rebuilt for about 115200 baud | 10 MHz (20 MHz option), the ROM image that is in the layout |
| QSPI | Tiny Tapeout QSPI PMOD in header JA: PSRAM A and flash | The board's own flash only; no PSRAM |
| Recorded as run on the board | The raycaster, 18 Dec 2026: textures from the PMOD's PSRAM and its flash, nearly 12 frames/s, SCK 20 MHz | Boot, UART echo and interrupt, flash read, SPI slave to f<sub>clk</sub>/10, JTAG debug, 40 reset and bank-switch cycles |
| Not recorded | `fpga/TEST_PLAN.md` has no results filled in; `spi_s_loop` has its wiring (SW12) but no result | SPI master is unreliable against its Raspberry Pi slave, put down to the Pi |

- **For the bench scripts use the Arty build.** `run_bench.py` and `mem_check.py` expect the layout's ROM and 520 clocks
  per bit; the Nexys build has a different ROM and rate. Neither script has been run on either board yet.
- **For the QSPI PMOD use the Nexys build.** Its JA pin map is the one [below](#memory-on-a-tiny-tapeout-qspi-pmod).
- **For the Lauterbach set, a change is needed.** Both builds reach the debug module through the FPGA's own TAP and tie
  off the SoC's `jtag_*` pins, so a probe has nothing to connect to and our TAP is not exercised. Build without the
  `FPGA_BSCAN` / `FPGA_BSCAN_DTM` define and bring the four `jtag_*` signals out to a spare PMOD header. That
  also settles the RV32E question in [the Lauterbach page](lauterbach.md).

An FPGA says nothing about silicon timing, power, pad drive and pulls, or the SRAM macros.

### Ask the organisers first

The organisers' schedule lists "Chips available for testing" as TBD and says nothing about packaging. wafer.space
has shipped earlier runs as bare dies or wire-bonded to a chip-on-board PCB. The board cannot be laid out until
these are answered:

1. Bare die, chip-on-board or packaged? If chip-on-board: its connector and pinout. If packaged: package and pin map.
2. Are all of chip 8's pads bonded, or a subset per team? Which of A12's 30?
3. Do the organisers supply a carrier or test board, or does each team make its own?
4. How many dies per team, and when?
5. May the other four designs on chip 8 stay unpowered while A12 runs? (Our ground is common with theirs.)

### Test board

Whatever carries the die, the board around it needs:

| Function | Detail |
| --- | --- |
| Supply | 3.3 V from a bench supply through a header, not a fixed regulator: stage 8 sweeps 3.0–3.6 V. A jumper or 1 Ω sense resistor in the `VDD` line for current. 100 nF and 10 µF close to the supply pads. |
| Clock | A socketed 10 MHz 3.3 V oscillator and an SMA or header for a generator, selected by jumper. 33 Ω series at the source. `clk` has no pull: never leave it open. The jumper's third position ties it to `VSS` (BU-822). |
| Reset | Push button with a 10 kΩ pull-up and RC or a supervisor (BU-003), plus a jumper to the debug header's RESET- pin. `rst_n` has no pull either. |
| UART | 3-pin header (TX, RX, GND). 1 kΩ in series with `uart_rx` (see back-powering below). A jumper in each line, and one to tie `uart_rx` to `VSS` (BU-822). The adapter's I/O supply pin, if it has one, to `VDD`. |
| JTAG | A 10-pin 1.27 mm MIPI10 header (the CombiProbe 2 plugs straight in) and the four signals on 0.1″ pins for an FT2232H. |
| GPIO | All 20 pads on 0.1″ headers with a ground pin beside each. |
| Fixtures | Jumper-selected: pull-downs on pads 8–15 (A); loop jumpers with pull-ups (B); two 12-pin PMOD sockets for a [QSPI PMOD](#memory-on-a-tiny-tapeout-qspi-pmod), one wired to pads 8–14 (D) and one to pads 4–7 (C). |
| Test points | `clk`, `rst_n`, `uart_tx`, `VDD`, `VSS`, with ground posts for scope probes. |
| Other designs | Ground their `VSS` pads. Bring nothing else of theirs to our circuits. |

The PSRAM must be the 3 V part, **APS6404L-3SQR**. AP Memory also sells 1.8 V parts under nearly the same name:
check the supply range in the datasheet of the exact part ordered.

**Back-powering.** With `VDD` off, anything that drives a pad high (an idle USB-UART TX line, a clock generator, a
debug probe) feeds the chip through the pad's protection diode. That corrupts the current readings in stage 1 and
can hold the chip half-powered. Power the board first and connect signals after; keep series resistors on
`uart_rx` and the generator input. In the 3.0–3.6 V sweep the adapter's 3.3 V signals are up to 0.3 V above
`VDD`, too little to turn the diodes on. Going lower needs [more care](#stage-8-characterisation).

**Handling.** Bare dies and chip-on-board parts have exposed bond wires and no protection beyond the pad ring: use
an earthed mat and wrist strap, and keep the current limit set whenever the board is powered.

## Equipment

| Item | Needed? | Used for |
| --- | --- | --- |
| Bench supply, adjustable 1.5–3.6 V, current limit, mA readout; LAN with SCPI commands if possible | yes | every stage; limit 50 mA at first power. `sweep.py` can drive a SCPI supply |
| Multimeter with a µA range | yes | BU-101, BU-102, pull currents |
| Oscilloscope, 100 MHz or better, two channels, ×10 probes | yes | `clk`, `uart_tx` bit time, GPIO edges |
| 3.3 V USB-UART that takes any baud (FTDI, CP2102N) | yes | boot, loading, the test runner |
| 10 MHz 3.3 V oscillator | yes | `clk` |
| JTAG: Lauterbach PowerDebug X51 + CombiProbe 2, and an FT2232H module | yes | stage 5 and debugging |
| ESD mat and wrist strap | yes | handling |
| Function generator, 1–16 MHz or more, 3.3 V CMOS square wave, single-pulse mode; LAN with SCPI if possible | for stage 8 | clock sweep, BU-840 |
| 10 kΩ potentiometer; 680 Ω, 1 kΩ, 3.3 kΩ and 1 MΩ resistors; 15 pF and 50 pF capacitors | for stage 8 | pad tests (8d) |
| Tiny Tapeout QSPI PMOD (two APS6404L-3SQR PSRAMs and a W25Q128 flash) | for suites `spim`, `qspi` | fixtures C and D |
| Logic analyser, 8 channels, 50 MS/s or better | useful | SPI and QSPI waveforms when a memory test fails |
| Frequency counter | useful | BU-602 (a scope's counter will do) |
| Temperature chamber, 0–70 °C or wider | for 8e | BU-851, BU-852 |
| Heat gun, freezer spray, thermocouple | if there is no chamber | BU-853 |
| Stereo microscope | if bare die or chip-on-board | inspecting bonds |

## Board fixtures

The firmware tests assume what the simulation's pad model gives them. On a board that means five set-ups; change
between them with jumpers.

| Fixture | GPIO pads | Used by |
| --- | --- | --- |
| A: bare | Nothing connected. 100 kΩ pull-downs on pads 8–15 (`gpio_regs` reads them with the outputs off and expects 0). No PSRAM, no pull-ups on 9 and 10. | stages 1–6, suite `core` |
| B: loop | Jumpers `gpio_4`→`gpio_0`, `gpio_5`→`gpio_1`, `gpio_6`→`gpio_2`, `gpio_3`→`gpio_7`, `gpio_15`→`gpio_16`, each net with a 10–100 kΩ pull-up (the simulation reads an undriven line as 1). A jumper to pull `gpio_17` to VDD by hand. | suite `loop` |
| C: SPI PSRAM | APS6404L on pads 4–7 (SS, SCK, MOSI, MISO): the QSPI PMOD, wired as [below](#memory-on-a-tiny-tapeout-qspi-pmod). Fixture B's jumpers removed. | suite `spim` |
| D: QSPI PSRAM | APS6404L on pads 8–14 (`CE_N[0]`), pull-ups on `gpio_9` and `gpio_10`, optional NOR on `CE_N[1]`: the QSPI PMOD has all of it. Fixture A's pull-downs on pads 8–14 removed. | suite `qspi`, PSRAM boot |
| E: pad access | One pad at a time to a scope probe, a 1 kΩ resistor to VDD or VSS, or a meter. | stage 6 pad tests |

`first_light` drives all 20 pads: run it on fixture A only, with no PMOD fitted.

### Memory on a Tiny Tapeout QSPI PMOD

The [QSPI PMOD](https://github.com/mole99/qspi-pmod) sold by Tiny Tapeout carries two APS6404L-3SQR PSRAMs, the part
our tests are written for, and a W25Q128JV flash. It has 10 kΩ pull-ups on all three chip selects and its own
decoupling, so it replaces the loose memories in fixtures C and D. It does not plug straight onto our pads in order:
wire a 12-pin PMOD socket like this. PMOD pin numbers are the connector's own (signals on 1–4 and 7–10).

| PMOD pin | PMOD signal | D: QSPI | C: SPI master |
| --- | --- | --- | --- |
| 1 | CS0, flash | `gpio_10` (`CE_N[1]`) | open |
| 2 | SD0 / MOSI | `gpio_11` (SIO0) | `gpio_6` (MOSI) |
| 3 | SD1 / MISO | `gpio_12` (SIO1) | `gpio_7` (MISO) |
| 4 | SCK | `gpio_8` (SCK) | `gpio_5` (SCK) |
| 7 | SD2 | `gpio_13` (SIO2) | 10 kΩ to 3.3 V |
| 8 | SD3 | `gpio_14` (SIO3) | 10 kΩ to 3.3 V |
| 9 | CS1, RAM A | `gpio_9` (`CE_N[0]`) | `gpio_4` (SS) |
| 10 | CS2, RAM B | open | open |
| 5, 11 | GND | `VSS` | `VSS` |
| 6, 12 | 3.3 V | `VDD` supply | `VDD` supply |

- RAM A goes to `CE_N[0]` and the flash to `CE_N[1]`, not in the PMOD's own CS0, CS1 order: the controller's PSRAM
  rules (QPI, tCEM) apply to `CE_N[0]` and its write protection to `CE_N[1]`.
- This wiring has run on hardware: the Nexys build uses the same pad-to-PMOD map for column D, at SCK 20 MHz with
  the FPGA's 12 mA drive. Column C has not been tried.
- An open chip select is held high by its pull-up, so that memory stays off the bus. No traces need cutting.
- Leave the PMOD's `CK` jumper (22 pF on SCK) open.
- Feed it from the same supply as `VDD`, so that neither side drives an unpowered chip. The PSRAMs' supply current
  then adds to any reading: take the PMOD off for the current measurements in stages 1 and 8.
- Keep the wires under about 10 cm with a ground wire beside SCK. SCK is 5 MHz at a 10 MHz clock, but three memories
  share each data line and our pads drive 4 mA.
- Take the PMOD off for `gpio_regs`: its pull-ups hold pads 9 and 10 high.
- Power-cycle the PMOD when moving it from D to C: the QSPI tests leave the PSRAM in QPI mode, where the SPI master's
  single-bit commands are not understood.
- One PMOD does C and D in turn; two save the re-plugging.

The PMOD's flash is not the N25Q032A the controller's block tests use, but the Nexys build has read and written it
(`fpga/sw/flash_writer.c`). Use it in single-bit mode only
(`QUAD_MODE` 0): the controller's quad mode also sends the opcode on four lines. The memory window reaches its first
4 MiB of 16. BU-711 and BU-712 test it.

`qspi_pmod` runs the whole PMOD in simulation on the full chip (`sw_qspi_pmod` in CI): the models are in
`hw/tb/models/qspi_pmod.py` and `w25q128jv.py`. They check the protocol and bus contention, not analogue timing.

## Stage 0: board without the die

| ID | Test | Pass |
| --- | --- | --- |
| BU-001 | Supply at the socket's `VDD` pin, no die | 3.3 V ± 3%, ripple under 50 mV |
| BU-002 | Clock at the socket's `clk` pin | Correct frequency, swings rail to rail, edges under 10 ns |
| BU-003 | Reset button | `rst_n` low while pressed, high when released, no bounce below 2 V after release (add an RC or a supervisor if there is) |
| BU-004 | USB-UART loop: its TX to its RX at the socket | Characters return at 19231 baud |
| BU-005 | JTAG header: VREF pin at 3.3 V, each signal reaches the socket | Continuity; no shorts between neighbours |

## Stage 1: power

| ID | Test | Pass | Record |
| --- | --- | --- | --- |
| BU-101 | Resistance `VDD`–`VSS` with the die fitted, unpowered | No short (well above 100 Ω) | Ω |
| BU-102 | Nothing connected but supply, clock and reset (no UART adapter, no probe). Hold `rst_n` low, clock running, raise the supply to 3.3 V with the limit at 50 mA | Current settles below 1 mA. The power model gives tens of µA for the core; the pads are not in the model, so the first good die sets the real figure. | µA |
| BU-103 | Release `rst_n` at 10 MHz | Current rises: about 8 mA expected at typical silicon, under 30 mA. No change at all means the clock or reset is not reaching the core. | mA |
| BU-104 | Press and release reset five times | Same two currents each time | — |

## Stage 2: clock and reset

| ID | Test | Pass |
| --- | --- | --- |
| BU-201 | `clk` at the pad | 10 MHz (or the chosen value), 40–60% duty |
| BU-202 | `rst_n` at the pad | Clean edges; high level at `VDD` |
| BU-203 | `uart_tx` while `rst_n` is low, and just after release | High in both |

## Stage 3: boot

Host baud is f<sub>clk</sub>/520 at every clock.

| ID | Test | Pass | Record |
| --- | --- | --- | --- |
| BU-301 | Release reset with a terminal open | `hi` and a newline, once, about 2 ms after `rst_n` rises | delay, ms |
| BU-302 | One bit of the `h` on the scope | 520 clocks: 52.0 µs at 10 MHz. This measures the clock the core sees. | µs |
| BU-303 | Send a newline, ten times | Each is echoed | — |
| BU-304 | Reset 20 times | `hi` every time, nothing else | count |
| BU-305 | Power-cycle 10 times, reset held low while the supply rises | `hi` every time | count |
| BU-306 | `uart_tx` levels and edges | Swings rail to rail into the adapter; rise and fall under 20 ns (4 mA drive) | ns |

## Stage 4: memory through the bootloader

```bash
sw/bringup/mem_check.py --port /dev/ttyUSB0 --hold 60
```

| ID | Test | Pass |
| --- | --- | --- |
| BU-401 | ROM window, all 256 words, against `sw/boot/boot.hex` followed by zeros | `ROM: … ok` |
| BU-402 | RAM, 0x4000_0000–0x4000_1fef: each word's address, its inverse, `0x55555555`, `0xaaaaaaaa` | `ok` for each; a failure names the bank and byte lane, which is one SRAM macro |
| BU-403 | The last pattern again after 60 s | `ok` |
| BU-404 | Repeat BU-402 after a reset and after a power cycle | Same |

## Stage 5: JTAG

With OpenOCD ([step 5 of the guide](bring-up.md#jtag)) or TRACE32 (`sw/bringup/trace32/first_contact.cmm`). Start
at 100 kHz TCK.

| ID | Test | Pass |
| --- | --- | --- |
| BU-501 | Scan the chain | One TAP, IR length 5, IDCODE `0x00000067` |
| BU-502 | Read ROM words through system bus access with the hart running | `40001197 80018193 40002117 fe810113` |
| BU-503 | Write and read a word in each RAM bank through system bus access | Reads back |
| BU-504 | Halt | Succeeds; `pc` in 0x0–0x3ff, `sp` (x2) = `0x40001ff0` |
| BU-505 | Write and read back x8–x15; read `misa` and `mvendorid` | Values return; the CSR reads go through the program buffer |
| BU-506 | Single-step four instructions | `pc` advances by 2 or 4 each time |
| BU-507 | Hardware breakpoint in the ROM, then a second one (there are two triggers) | The hart stops at each. A third is refused. |
| BU-508 | Resume, then send a newline on the UART | Echoed: the hart is running again |
| BU-509 | Raise TCK: 400 kHz, 1 MHz, 2 MHz, repeating BU-502 | Record the highest that works; use 1 MHz or less at a 10 MHz clock |
| BU-510 | Load and start `first_light` with JTAG alone (`load_ram.cmm`, or the same sequence in OpenOCD) | `UP` on the UART without any `W` or `B` sent |
| BU-511 | Write 0 to the bank switch register `0x7fff_fffc` through system bus access | `hi` again: back in the bootloader with no reset pulse |
| BU-512 | Hart reset from the debugger after BU-510 | The RAM image restarts (`UP` again); GPIO registers keep their values |

BU-510 and BU-511 run in simulation as `jtag_load` in the `bringup` target.

## Stage 6: `first_light` and the pads

Fixture A. Load it over the UART (`load_fw.py`) or over JTAG.

| ID | Test | Pass | Record |
| --- | --- | --- | --- |
| BU-601 | Banner and echo | `UP`, then every byte sent comes back | — |
| BU-602 | `gpio_0` on a frequency counter | f<sub>clk</sub>/64: 156.25 kHz at 10 MHz | Hz |
| BU-603 | Each of `gpio_1` … `gpio_19` on the scope | f<sub>clk</sub>/2<sup>n+6</sup> on pad n. This proves each pad's output path and bond. | per pad |
| BU-604 | Edges on one pad with a 15 pF probe, `GPIO_SL` 0 then 1 | Record rise and fall; slow slew is visibly slower | ns |
| BU-605 | Output levels with 1 kΩ to VSS (pad high) and to VDD (pad low) | Within 0.4 V of the rail at about 3 mA | V |

The input side and the pad controls need a debugger. Halt the hart (or use system bus access with it running in the
bootloader after a reset), then write the GPIO registers at `0x8000_4000`:

| ID | Test | Pass |
| --- | --- | --- |
| BU-611 | `GPIO_IE` = `0xfffff`, all outputs off. Tie each pad high, then low, through 1 kΩ and read `GPIO_IN` (`0x8000_4004`) | The pad's bit follows, and no other bit moves. Proves every input path. |
| BU-612 | `GPIO_PU` (`0x8000_401c`) bit set, pad left open | `GPIO_IN` bit reads 1; a meter from the pad to VSS shows the pull-up current (tens of µA) |
| BU-613 | `GPIO_PD` (`0x8000_4020`) bit set, pad left open | Reads 0; pull-down current to VDD |
| BU-614 | `GPIO_IE` bit clear, pad tied high | Reads 0: the input buffer is off |
| BU-615 | Fixed pulls: `jtag_tck` open reads low on a meter, `jtag_tms` and `jtag_tdi` high | As stated |

Check the register offsets against `sw/src/drivers/gpio/` before use.

## Stage 7: firmware tests

```bash
sw/bringup/run_bench.py --port /dev/ttyUSB0 --die D01 --suite core
```

The runner builds each test, asks for a reset (or pulses RTS or DTR with `--reset`), loads the image with every
block read back, plays the host's side, and waits for the firmware's `TEST_RESULT` line. Transcripts and
`summary.csv` go to `build/bench/<die>_<time>/`. Images are always built with `--baud 19231`, which is 520 clocks
per bit like the ROM, so only the host baud changes with the clock.

| ID | Suite | Fixture | Tests | Notes |
| --- | --- | --- | --- | --- |
| BU-701 | `core` | A | `hello_world`, `fibonnaci`, `stdlib_mem`, `stdlib_str`, `stdlib_strtoul`, `stdlib_fmt_conv`, `stdlib_fmt_width` | CPU, M extension, RAM, UART TX |
| BU-702 | `core` | A | `uart_echo`, `uart_irq` | UART RX, the RX interrupt. The runner sends the input. |
| BU-703 | `core` | A | `rom_oob`, `bus_fault` | ROM window CRC (compared with `boot.hex`), bus error traps |
| BU-704 | `core` | A | `gpio_regs` | Needs the pull-downs on pads 8–15 and a start from `rst_n` |
| BU-705 | `loop` | B | `spi_s_loop` | The SPI master drives the chip's own SPI slave; ATTN interrupt through pad 16 |
| BU-706 | `loop` | B | `irq_sources` | All seven interrupt sources. The runner sends `A` and a break; it then asks you to pull `gpio_17` high. |
| BU-707 | `spim` | C | `spi_m`, `reset_inflight` | Over the PSRAM's tCEM at any clock: a functional check only |
| BU-708 | `qspi` | D | `qspi`, `qspi_mem`, `qspi_xip`, `qspi_bench` | In spec only at 8.5 MHz or above. `qspi_bench` reports cycle counts: record them. |
| BU-709 | — | D | PSRAM boot: `FW_TEST=stdlib_mem build_fw.sh --link psram --baud 19231`, then `load_fw.py --psram` | `TEST_RESULT: PASS` from code running in the PSRAM |
| BU-710 | — | D | `qspi_dbg`, by hand with a debugger | The firmware waits for the debugger to read and write the PSRAM window; the steps are in `drive_qspi_dbg` (`hw/tb/top/test_soc.py`) |
| BU-711 | — | D, QSPI PMOD | Flash ID with a debugger, at the bootloader prompt: write `0x7f00` to `GPIO_ALTSEL` (`0x8000_400c`) and `0x7800` to both `GPIO_IE` (`0x8000_4018`) and `GPIO_SYNC_EN_N` (`0x8000_4014`: at this SCK the synchronisers would shift the data); write `0` to QSPI `CTRL` (`0x8000_5000`), then `0x009f001b` to `CMD` (`0x8000_5004`); read `DATA` (`0x8000_5010`). Do it twice: on the Arty the first transaction after the pads switch to QSPI could return wrong data | Low three bytes `0x1840ef` on the PMOD used with the Nexys (Winbond, W25Q128). The published schematic names a -JVSIM part, whose middle byte may differ. All `00` or `ff`: wiring or chip select. |
| BU-712 | `pmod` | D, QSPI PMOD | `qspi_pmod` | Flash ID, write protection, erase, program and read back, then the PSRAM on the same bus. **Erases the flash's 4 KiB sector at `0x3FF000`**; the Nexys raycaster's textures are in the first 192 KiB and are not touched. |

Not run on the bench: `gpio_echo` needs a pattern generator on pads 0–7 that follows the firmware's handshake, and
`gpio_sync` measures pad edges against the clock from inside the simulation. BU-603 and BU-611 cover the same pads.

## Stage 8: characterisation

Stages 1–7 say whether a die works. This stage measures how well, and how that varies from die to die. Do 8a on
every good die, and 8b to 8e on two or three.

**Limits.** Keep `VDD` at 3.6 V or below. Sign-off covers 3.0–3.6 V and −40 to 125 °C at 10 MHz; anything outside that
is a measurement, not a requirement.

**Below 3.0 V.** A 3.3 V clock, UART line or probe feeds a lower `VDD` through the pads' protection diodes. The chip
then runs from its signals rather than the supply, the reading is a false pass, and the current stresses the pads. A
series resistor limits that current but does not stop it. So for BU-804 and BU-821:

- The generator's high level, the UART adapter's I/O voltage and the `rst_n` pull-up all follow `VDD`: change
  the generator's level at every step, and power the adapter's I/O pin from the board's `VDD`. Take off the debug
  probe and any PMOD.
- Lower the signal levels before lowering `VDD`, and raise `VDD` before raising them.
- Record `VDD` measured at the chip, not the supply's display. If it reads higher than the supply is set to, something
  is still feeding the chip: stop and find it.
- `sweep.py` refuses points below 3.0 V without `--io-follows-vdd`. It does not set the signal levels, so
  below 3.0 V run it one voltage at a time.

### 8a: speed and voltage

Fixture A, suite `core`. `sweep.py` runs the grid, prints the shmoo and names the first test to fail at each point:

```bash
sw/bringup/sweep.py --port /dev/ttyUSB0 --die D01 --reset rts --volts 3.0,3.15,3.3,3.45,3.6 --mhz 8,10,11,12,13,14,15,16
```

Results are saved after every test; a point that stops early is
marked `INCOMPLETE`, not left out. It asks for each setting, or sets them itself over SCPI with `--psu` and `--gen`. With `--reset rts`, wire the
adapter's RTS to `rst_n` through a diode or open-drain buffer, so that it shares the net with the button.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-801 | Highest clock at 3.3 V, room temperature. Start at 8 MHz, go up in 1 MHz steps until `core` fails, then narrow it in 0.2 MHz steps | At least 10 MHz. Timing analysis gives 10.7 MHz at the slow corner (125 °C, 3.0 V) and 13.3 MHz at typical | highest passing clock |
| BU-802 | Supply at 10 MHz: 3.0, 3.15, 3.3, 3.45, 3.6 V | Passes at all five | pass or fail |
| BU-803 | Shmoo: the full grid above | Highest clock rises with voltage. A failure that does not move with the clock is hold or a fault, not setup | grid |
| BU-804 | Low-voltage limit at 10 MHz and at 1 MHz: down from 3.0 V in 0.1 V steps | No requirement. If 1 MHz fails at nearly the same voltage as 10 MHz, the limit is not logic speed: suspect the SRAMs, the pads or the board | lowest passing voltage |
| BU-805 | What fails first, at the lowest failing clock of BU-801: repeat ten times, then run `mem_check.py` at that clock | The same test each time. `mem_check.py` clean points at the CPU, not the SRAMs. Compare with the worst paths in the layout's timing report | test, `FAIL` line, repeatability |

Typical and fast corners predict nearly the same clock (13.3 and 13.7 MHz), which suggests that a path with a fixed
allowance in the constraints, such as an assumed board delay, sets the number there. So a typical die may run
`core` faster than 13.3 MHz.

### 8b: power

Nothing connected but supply, clock, reset and the UART. Take the UART adapter off for the reset reading.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-811 | Current in reset at 0 Hz (clock stopped low), 1, 5 and 10 MHz | A straight line. The 0 Hz point is leakage, the slope is the ungated clock root and the pads | µA |
| BU-812 | Current running `power_modes` at 10 MHz, 3.3 V. Load it, then send `i` (waiting), `a` (ALU), `m` (multiply and divide), `r` (RAM reads), `w` (RAM writes) and `x` to end | Model: about 8 mA with default activity. `w` should be the highest or close to it, since it switches the SRAMs | mA per mode |
| BU-813 | BU-812's `i` and `w` at 1, 5 and 10 MHz | A straight line; the intercept matches BU-811 | mA |
| BU-814 | BU-812's `i` and `w` at 3.0, 3.3 and 3.6 V | Rises roughly with voltage | mA |
| BU-815 | `qspi_bench` on fixture D with the PMOD's supply taken from a separate 3.3 V source, grounds joined, both supplies switched together | Our `VDD` only | mA |

Compare BU-812 with the power report, and use the highest figure to check the supply-current limits in the
layout's electromigration report.

### 8c: SRAM

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-821 | Lowest read and write voltage: `mem_check.py` at 1 MHz from 3.0 V down in 0.1 V steps | No requirement. A full pass takes several minutes at 1 MHz (1923 baud) | voltage, and the bank and lane that fails first |
| BU-822 | Data retention: `mem_check.py --retention`, which prompts for [each step](#retention-procedure). Start at 2.5 V, down in 0.2 V steps, then the 0 V control | No requirement. At 0 V the data must be **lost** | lowest `VDD`, measured at the chip, that keeps the data |
| BU-823 | BU-402 hot and cold | Passes | temperature |

#### Retention procedure

1. At 3.3 V the script writes a pattern and reads it back. The bootloader does not use the words that are checked.
2. Jumper `rst_n` to `VSS` and leave it there.
3. Stop the clock, disconnect it and tie `clk` to `VSS`.
4. Disconnect both UART lines at the board and tie `uart_rx` to `VSS`. Take off the debug probe and any PMOD. Nothing
   may now drive the chip above `VSS`.
5. Lower `VDD` to the test voltage, measure it at the chip, and wait 10 s.
6. Set `VDD` back to 3.3 V, and only then reconnect the clock and the UART. Take the jumper off `rst_n` last.
7. The script reads the pattern back and records the voltage you measured.

**The 0 V control.** Finish with one run that switches the supply off and shorts `VDD` to `VSS` through 100 Ω for 60 s
at step 5. The script must report the data lost. If it is kept, the chip was still being fed and the earlier passes
do not count.

A failure that is always the same bank and lane is one macro; failures across all eight are the supply or the logic.

### 8d: pads and interfaces

Use one pad of each kind on every die, and all pads on one die. Drive the registers with a debugger as in stage 6.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-831 | Input thresholds: a potentiometer on the pad, `GPIO_IE` set, read `GPIO_IN` while turning it slowly up, then down. `GPIO_CS` 0 (CMOS), then 1 (Schmitt) | CMOS near half of `VDD`, the same both ways. Schmitt: the up threshold is above the down one | both thresholds, V |
| BU-832 | Output strength: pad high into 3.3 kΩ, 1 kΩ and 680 Ω to VSS; pad low from the same to VDD | Within 0.4 V of the rail at 4 mA or less | V at each load |
| BU-833 | Pulls: current into a pad held at 0 V with `GPIO_PU` set, and at `VDD` with `GPIO_PD` set | Tens of µA | µA |
| BU-834 | Leakage: `GPIO_IE`, pulls and output off; 1 MΩ from the pad to VDD, then to VSS. Measure across the resistor with a 10 MΩ or higher meter and allow for its loading | Close to 0 V (1 V is 1 µA) | V |
| BU-835 | Edges with 15 pF and 50 pF, `GPIO_SL` 0 and 1 | Compare with the pad library's figures | ns |
| BU-836 | UART tolerance at a 10 MHz clock: `run_bench.py --tests uart_echo --baud` at 19231 ± 1, 2, 3, 4 and 5% | Passes to at least ± 2% | widest passing range |
| BU-837 | SPI slave against an external host: 0.5, 1, 1.5, 2 and 2.5 MHz SCK at a 10 MHz clock | Passes to 1 MHz (f<sub>clk</sub>/10). The Arty build passed at 1 MHz and failed at 2 MHz | highest SCK |
| BU-838 | QSPI PSRAM and flash (`qspi` and `pmod` suites, fixture D) at 8.5, 9.83 and 10 MHz, 3.0–3.6 V | Passes | per point |
| BU-839 | TCK sweep (BU-509) at 1, 5 and 10 MHz clocks | Works at f<sub>clk</sub>/10 | highest TCK |
| BU-840 | Shortest reset: single low pulses on `rst_n` from the generator, 10 µs down to 50 ns | `hi` after each, or no reset at all; never a hang | shortest that works |

### 8e: temperature and time

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-851 | BU-801, BU-802 and BU-811 at 0, 25 and 70 °C in a chamber, 15 minutes at each before measuring | 10 MHz passes at all three. Highest clock falls and leakage rises with heat | per temperature |
| BU-852 | BU-802 at −40 and 125 °C, only if every part on the board and the die's packaging are rated for it | Passes: these are the sign-off corners | per temperature |
| BU-853 | Without a chamber: heat gun and freezer spray with a thermocouple on the package, `core` at 10 MHz | Passes. Rough: record it as a go/no-go only | reading |
| BU-854 | Soak: `core` in a loop for 8 hours at 10 MHz, 3.3 V, and one hour at 3.0 V hot | No failure | passes, failures |
| BU-855 | Repeat BU-801 and BU-811 on the first die after all other tests | Within 2% of the first readings | drift |

### Across dies

Test at least five dies if that many arrive, and report how many you had: five show the size of the spread, not a
yield. Do not leave out the bad ones.

| Measurement | Die 1 | Die 2 | Die 3 | Die 4 | Die 5 | Min | Median | Max |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Stages 1–7 passed | | | | | | | | |
| BU-801 highest clock at 3.3 V, MHz | | | | | | | | |
| BU-804 lowest voltage at 10 MHz, V | | | | | | | | |
| BU-811 leakage, µA | | | | | | | | |
| BU-812 `i` and `w`, mA | | | | | | | | |
| BU-821 SRAM lowest voltage, V | | | | | | | | |
| BU-822 SRAM retention, V | | | | | | | | |

Leakage and highest clock should rise together: a fast die leaks more. A die that is slow and leaky, or has a
reset current far from the others, has a fault rather than a process shift.

## Record

One row per die per session. Keep `summary.csv` from each runner session with it.

| Field | Value |
| --- | --- |
| Die and package label | |
| Chip 8 version and A12 layout (rh4c or signoff7) | |
| Date, operator, board revision | |
| Repository commit the firmware was built from, host adapter, debugger and its software version | |
| Supply voltage, clock source and frequency | |
| BU-102 reset current, BU-103 running current | |
| BU-301 greeting delay, BU-302 bit time | |
| BU-401–404 memory | |
| BU-501 IDCODE, BU-509 highest TCK | |
| BU-602 `gpio_0` frequency | |
| BU-603 pads that toggle, BU-611 pads that read | |
| Suites: `core`, `loop`, `spim`, `qspi` (passed / run) | |
| Stage 8: the `sweep.py` folder and the table [across dies](#across-dies) | |
| Anything unexpected | |

## What to watch for

- A host that sends `B` before the bootloader's last reply has left can see one stray `0x00`
  ([known issues](../system/known-issues.md#uart-a-tx-flush-can-send-0x00)). The runner and `load_fw.py` wait.
- Do not leave a debugger window open on UART `RXDATA` or `STATUS`: reading them pops the FIFO and clears the error
  flags.
- Never write `dtmcs.dmihardreset` during a session
  ([known issues](../system/known-issues.md#jtag-dmihardreset-can-repeat-the-interrupted-dmi-access)).
- Every output is 4 mA: an LED needs a transistor or 2 mA or less.
- A wrong result at every clock points at hold or a fault; one that goes away at a slower clock points at setup.
