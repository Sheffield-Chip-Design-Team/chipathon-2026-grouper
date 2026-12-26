---
title: "Bring-up test plan"
---

The numbered tests for a GrouperSoC die, in the order to run them, with what to measure and what counts as a pass.
[Bench bring-up](bring-up.md) explains each step and what to suspect when one fails; this page is the checklist and
the record. [Lauterbach TRACE32](lauterbach.md) covers the JTAG steps on the PowerDebug.

Each stage needs only the stages before it. Stop at the first failure and use the
[failure table](bring-up.md#when-a-step-fails). Record every result, including passes: the numbers from a good die
are what a marginal one is compared with.

## Protecting the chip

Few dies will arrive and none can be replaced. These rules come before every test on this page.

**Limits**

| Quantity | Never exceed | Set by |
| --- | --- | --- |
| `VDD`, measured at the chip | 3.0 to 3.45 V | Supply set by hand; over-voltage trip at 3.6 V. Sign-off covers 3.0–3.6 V; the gap is for supply error and overshoot. |
| Chip current, across the sense resistor | 20 mA in reset, 50 mA running | You, reading it. The supply cannot see it: the oscillator, buffers and PMOD are on the same supply |
| Supply current | The board's own current from BU-011 plus the chip's limit above | Supply current limit |
| Any pad | Between `VSS` and `VDD` | Buffers powered from `VDD` ([test board](#test-board)) |
| Load on an output pad | 3.5 mA (1 kΩ or more) | The pads are fixed at the 4 mA drive. This is our working limit, not a library rating. |
| Temperature | 25 to 70 °C, chamber only | Lower, if any part or the package is rated for less |

**Power on**, every time, including power cycles:

1. Cables are plugged in with the power off. Everything that drives the chip is quiet: clock source disabled, UART
   adapter's port closed, debugger down (TRACE32 started, `SYStem.Down`), external hosts off. `rst_n` is held low.
2. Look at the fixture on the board. Say which one it is before going on.
3. Switch the supply on, already set to 3.3 V with its limits. Read `VDD` and the current at the chip.
4. Clock on, then open the UART port. Release `rst_n`. Attach the debugger last: `rst_n` also resets the TAP.

**Power off** is the reverse: debugger down, `rst_n` low, UART port closed and clock off, then the supply. Wait until
`VDD` reads below 0.1 V before unplugging anything.

**Change a fixture, jumper, PMOD or probe cable only with the power off.** `first_light` drives all 20 pads, and a
bank switch, a halt or a hart reset does not turn them off. Fitting the loop links then joins two driven outputs.

**Touching a pad.** A ×10 scope probe or a voltmeter may go on any pad at any time. A load, a wire, a current meter or a
voltage may not: fit it with the power off, or first put the pads in the safe state. A test that needs a load while
firmware drives the pad (BU-604, BU-605) has it fitted with the power off, before the firmware is loaded.

**The safe state:** reset with `rst_n`, then with the debugger write 0 to
`GPIO_ALTSEL` (`0x8000_400c`), `GPIO_OE` (`0x8000_4008`), `GPIO_PU` (`0x8000_401c`) and `GPIO_PD` (`0x8000_4020`) and read
them back. Clearing `GPIO_OE` alone is not enough: with `ALTSEL` set, the SPI and QSPI clock and select pads drive
regardless of it. Every connection from a pad to `VDD`, `VSS` or another pad goes through 1 kΩ or more.

**Switch off at once** if the supply is in current limit for longer than it was in BU-006 (charging the board's capacitors
takes a few milliseconds and is normal), the current changes without a change in the test, `VDD` at
the chip differs from the setting by more than 50 mV, or the package is warm to the touch. Do not reset or retry: find
the cause with the die out.

**One die at a time.** Take the first die through stages 1 to 7 before powering a second. If a die fails stage 1, go
back to stage 0 before fitting another.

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
| FPGA board running the same RTL | Not required, recommended | A known-good "chip" before silicon, and later the way to tell a board or host fault from a silicon fault. We have one, a [Nexys A7-100T](#fpga-rehearsal). |

### FPGA rehearsal

The bring-up board is a **Nexys A7-100T** (the same board as the Nexys 4 DDR). Check the label: the bitstreams are for
the XC7A100T and do not load on an A7-50T. The SoC RTL is `main`'s apart from the debug `ifdef`. Everything is on the
branch `fpga/trace32`; `fpga/README.md` covers the board.

| | Target `trace32` | Target `nexys4ddr` |
| --- | --- | --- |
| Use for | The bench scripts, the Lauterbach set, OpenOCD through an FT2232H | The demo, the raycaster, the QSPI PMOD at speed |
| Clock and ROM | 10 MHz, the ROM image that is in the layout | 40 MHz, bootloader rebuilt for about 115200 baud |
| JTAG | The SoC's own `jtag_*` pins and reset, on header JB | Through the FPGA's TAP, where a probe has nothing to connect to |
| QSPI | Tiny Tapeout QSPI PMOD in header JA: PSRAM A and flash | The same |
| SPI master | The same PMOD in header JC with SW10 up: PSRAM A | On-board accelerometer only |
| Recorded as run on the board | Nothing: simulated, bitstream not built yet | The raycaster, 18 Dec 2026, on RTL from before the present SPI slave: textures from the PMOD's PSRAM and its flash, nearly 12 frames/s, SCK 20 MHz |

- `run_bench.py` and `mem_check.py` expect the layout's ROM and 520 clocks per bit, so they need `trace32`. Neither
  has been run on the board yet.
- Wiring and steps T1 to T11 are in `fpga/TRACE32.md`. They also settle the RV32E question in
  [the Lauterbach page](lauterbach.md).
- The JA pin map for the PMOD is the one [below](#memory-on-a-tiny-tapeout-qspi-pmod).
- Every suite runs on this board: `core`; `loop` (SW12 joins the pads inside the FPGA); `qspi` and `pmod` with the PMOD
  in JA; `spim` with it in JC. Switch settings are in `fpga/TRACE32.md`.
- **Run `spim` here before a die.** The SPI master has not yet worked reliably with anything outside the chip: on the
  Arty, with a Raspberry Pi emulating the PSRAM in software, it mostly passed at 100 kHz and lost bytes from 250 kHz up.
  That was put down to the Pi, which was also reporting under-voltage, but no real memory has been tried.
- `fpga/TEST_PLAN.md` has no results filled in.
- There is one board, so a fault in it cannot be told from a fault in the design by swapping it. Run the demo first.

The team's earlier Arty A7 build (`timn/arty-fpga-emulation`) is not part of this bring-up. Its results are quoted
below only as figures to compare with.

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
| Supply | From a bench supply through a **keyed** connector, so it cannot go in backwards: stage 8 sweeps 3.0–3.45 V. On the board: reverse-polarity protection and an over-voltage cut-off or clamp that acts at about 3.6 V, chosen by the board designer. A 1 Ω sense resistor in the chip's own `VDD` branch, after the points where the PMOD, the buffers and the bleed resistor split off. In series with it, posts for a µA meter with a **switch across them, closed except while reading the reset current**: a meter on its µA range can drop most of the supply once the chip runs. 100 nF and 10 µF **on the chip's side of both**, close to the supply pads: the model's current peaks at about 0.6 A for under 10 ns at a clock edge, which the capacitors must supply, not the resistor. A bleed resistor (10 kΩ) so that `VDD` falls to zero when switched off. |
| Input buffers | **Every signal driven into the chip** (`clk`, `uart_rx`, the four JTAG lines, any external SPI host) goes through a logic buffer powered from the chip's `VDD`, of a family with 5 V-tolerant inputs and a powered-off (I<sub>off</sub>) rating, such as 74LVC1G125. Its output cannot go above `VDD`, and with `VDD` off it drives nothing. That covers generator overshoot, adapter levels and back-powering in one part. Buffer `uart_tx` and `jtag_tdo` on their way out for the same reason. **No buffer input may float**: with nothing plugged in it can oscillate, and on TCK that clocks random commands into the debug module. The chip's own pulls are on the far side and do not help. Pull each input at the buffer with 100 kΩ: `jtag_tck` down, `jtag_tms` and `jtag_tdi` up to `VDD`, and the inputs of the UART and clock buffers as below. The output enables of the three JTAG input buffers go to a switch, so that BU-615 can see the chip's own pulls. Check the exact part's datasheet for both ratings. |
| Clock | A socketed 10 MHz 3.3 V oscillator **with an enable pin on a switch**, so that the clock can be started with the power on, and an SMA for a generator. A jumper, moved only with the power off, selects one into the buffer's input with a 100 kΩ pull-down there: `clk` has no pull of its own, and the buffer then holds it low when no source is connected. 33 Ω series at the buffer's output. |
| Reset | An open-drain reset supervisor on `VDD` with a 10 kΩ pull-up to `VDD`: it holds `rst_n` low until `VDD` is good. Threshold about 2.6 V: the common 2.93 V parts can trip at the 3.0 V end of the sweep. These parts hold reset for some 0.1 to 0.6 s after the button or debugger lets go; measure it in BU-003. `grouper.cmm SRST` waits 1 s. The push button, the adapter's RTS (through an open-drain buffer) and the debug header's RESET- all go to its manual-reset input, so that nothing else drives `rst_n`. |
| UART | 3-pin header (TX, RX, GND) to the buffers, with a 100 kΩ pull-up to `VDD` at the `uart_rx` buffer's input so that the line idles high with no adapter. **Never connect a supply pin of the adapter to the board**: on many modules it is an output. |
| JTAG | A 10-pin 1.27 mm MIPI10 header (the CombiProbe 2 plugs straight in) and the four signals on 0.1″ pins for an FT2232H. |
| GPIO | All 20 pads on 0.1″ headers with a ground pin beside each. No bare `VDD` pin next to them: bring `VDD` out through 1 kΩ for the pad tests. |
| Fixtures | One plug-in card per fixture is safer than loose jumpers: only one can be fitted, and it carries its letter. A: pull-downs. B: loop links, 1 kΩ each, and the `gpio_17` push button. C and D: a 12-pin PMOD socket for a [QSPI PMOD](#memory-on-a-tiny-tapeout-qspi-pmod), wired to pads 4–7 or 8–14, with 100 Ω in each signal. |
| Test points | `clk`, `rst_n`, `uart_tx`, `VDD`, `VSS`, with ground posts for scope probes. |
| Other designs | Ground their `VSS` pads. Bring nothing else of theirs to our circuits. |

The PSRAM must be the 3 V part, **APS6404L-3SQR**. AP Memory also sells 1.8 V parts under nearly the same name:
check the supply range in the datasheet of the exact part ordered.

**Back-powering.** With `VDD` off or low, anything that drives a pad high (an idle USB-UART TX line, a clock generator,
a debug probe) feeds the chip through the pad's protection diode. It stresses the pad, corrupts the current readings
and can hold the chip half-powered. The buffers prevent it; the [power sequence](#protecting-the-chip) is the second
line of defence. **If the board has no buffers, do not run stage 8**, and disconnect every signal before each power
cycle.

**Handling.** Bare dies and chip-on-board parts have exposed bond wires and no protection beyond the pad ring: use
an earthed mat and wrist strap, touch the board's ground first, and keep the current limit set whenever the board is
powered. Do not probe the die or its bond wires. Keep an unused die in its anti-static carrier.

## Equipment

| Item | Needed? | Used for |
| --- | --- | --- |
| Bench supply with settable current limit, **over-voltage trip**, remote sense or a meter at the chip, and mA readout. LAN with SCPI is useful | yes | every stage. `sweep.py` can read a SCPI supply; it never sets one |
| Multimeter with a µA range | yes | BU-101, BU-102, pull currents |
| Oscilloscope, 100 MHz or better, two channels, ×10 probes | yes | `clk`, `uart_tx` bit time, GPIO edges |
| 3.3 V USB-UART that takes any baud (FTDI, CP2102N) | yes | boot, loading, the test runner |
| 10 MHz 3.3 V oscillator | yes | `clk` |
| JTAG: Lauterbach PowerDebug X51 + CombiProbe 2, and an FT2232H module | yes | stage 5 and debugging |
| ESD mat and wrist strap | yes | handling |
| Function generator, square wave to 16 MHz. Set **load: high impedance**, **low level 0 V, high level 3.3 V** (levels, not amplitude and offset: at a 50 Ω setting it puts out twice the voltage), output off. LAN with SCPI is useful | for stage 8 | clock sweep. Checked in BU-007 first |
| 330 Ω resistor as a dummy load (10 mA) | yes | BU-006 |
| 10 kΩ potentiometer; 1 kΩ, 3.3 kΩ and 1 MΩ resistors; 15 pF and 50 pF capacitors | for stage 8 | pad tests (8d) |
| Tiny Tapeout QSPI PMOD (two APS6404L-3SQR PSRAMs and a W25Q128 flash) | for suites `spim`, `qspi` | fixtures C and D |
| Logic analyser, 8 channels, 50 MS/s or better | useful | SPI and QSPI waveforms when a memory test fails |
| Frequency counter | useful | BU-602 (a scope's counter will do) |
| Temperature chamber, 25–70 °C, with its own over-temperature trip | for 8e | BU-851. No chamber, no temperature tests |
| Stereo microscope | if bare die or chip-on-board | inspecting bonds |

## Board fixtures

The firmware tests assume what the simulation's pad model gives them. On a board that means five set-ups. **Power off
before changing one.** The runner asks which is fitted (`--fixture`) and refuses a test that does not belong on it:
`gpio_regs` drives pads 8–15, and with the PMOD on them it would select both memories and fight them on the data lines.

| Fixture | GPIO pads | Used by |
| --- | --- | --- |
| A: bare | Nothing connected. 100 kΩ pull-downs on pads 8–15 (`gpio_regs` reads them with the outputs off and expects 0). No PSRAM, no pull-ups on 9 and 10. | stages 1–6, suite `core` |
| B: loop | 1 kΩ links `gpio_4`→`gpio_0`, `gpio_5`→`gpio_1`, `gpio_6`→`gpio_2`, `gpio_3`→`gpio_7`, `gpio_15`→`gpio_16`, each with a 47–100 kΩ pull-up on the input's side (the simulation reads an undriven line as 1). The 1 kΩ keeps two outputs that meet by mistake under 3.5 mA. `gpio_17`: 100 kΩ to VSS, and a push button to VDD through 1 kΩ. | suite `loop` |
| C: SPI PSRAM | APS6404L on pads 4–7 (SS, SCK, MOSI, MISO): the QSPI PMOD, wired as [below](#memory-on-a-tiny-tapeout-qspi-pmod). Fixture B's links removed. | suite `spim` |
| D: QSPI PSRAM | APS6404L on pads 8–14 (`CE_N[0]`), pull-ups on `gpio_9` and `gpio_10`, optional NOR on `CE_N[1]`: the QSPI PMOD has all of it. Fixture A's pull-downs on pads 8–14 removed. | suite `qspi`, PSRAM boot |
| E: pad access | One pad at a time to a scope probe, or through 1 kΩ or more to VDD, VSS or a meter, after the [safe-state check](#protecting-the-chip). | stage 6 pad tests |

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
- Column D has run on hardware: the Nexys build uses the same pad-to-PMOD map, at SCK 20 MHz with the FPGA's 12 mA
  drive. Column C is in the `trace32` build (header JC) and passes in simulation; it has not run on a board.
- An open chip select is held high by its pull-up, so that memory stays off the bus. No traces need cutting.
- Leave the PMOD's `CK` jumper (22 pF on SCK) open.
- Feed it from the same supply as `VDD`, never from another one: two supplies do not rise, fall or trip together, and
  the powered side then drives the other through the signals. Its current adds to the supply's reading; the sense
  resistor in the chip's own branch does not see it.
- Fit and remove it with the power off.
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
| BU-003 | Reset button and the debug header's RESET- | `rst_n` low while pressed, then one clean rise. Record how long the supervisor holds it after release: under 0.8 s, or lengthen the wait in `grouper.cmm` |
| BU-004 | USB-UART loop: its TX to its RX at the socket | Characters return at 19231 baud |
| BU-005 | JTAG header: VREF pin at 3.3 V, each signal reaches the socket. Then with **no probe plugged in** | Continuity; no shorts between neighbours. With no probe, TCK is steady low and TMS and TDI high at the socket, also with a hand near the header |
| BU-006 | Supply behaviour on a scope at the socket, 330 Ω across `VDD`–`VSS`: switch on, switch off, connect and disconnect the load, record how long the switch-on stays in current limit, overload it with 33 Ω until it goes into current limit, and recover | `VDD` never above 3.45 V or below −0.3 V. The over-voltage trip works when set just below 3.3 V; put it back to 3.6 V |
| BU-007 | Generator at the socket's `clk` pin, through the buffer: every frequency of the sweep | Low and high within 0.3 V of `VSS` and `VDD`, ringing included |
| BU-008 | Back-powering: supply **off**, everything else connected and on (UART, generator, probe) | `VDD` and every signal pin of the socket below 0.1 V |
| BU-009 | Each fixture card, on a meter with the board unpowered | The links and resistors it should have, and no short from any pad to `VDD`, `VSS` or its neighbour |
| BU-010 | Rehearse stages 1 to 3 with 330 Ω in place of the die, saying each step of the power sequence | Done without a step out of order |
| BU-011 | The board's own current, no die: supply current with the clock off, at 10 MHz, and with each fixture card and the PMOD fitted | Steady, and close to the parts' datasheets. Write it on the board: the supply's limit is this plus the chip's limit, and `sweep.py --max-ma` is this plus 40 |

Do not fit a die until all eleven pass.

## Stage 1: power

| ID | Test | Pass | Record |
| --- | --- | --- | --- |
| BU-101 | Resistance `VDD`–`VSS` with the die fitted, unpowered and every cable off. Meter's positive lead on `VDD`: the other way round it turns on the protection diodes | No short (well above 100 Ω) | Ω |
| BU-102 | Fixture A; no UART adapter, no probe. Hold `rst_n` low, clock disabled, meter switch closed, supply already set to 3.3 V with its limit at the BU-011 figure plus 20 mA: switch it on. If the sense resistor shows under 1 mA, open the meter switch and read the current; enable the clock and read it again. **Close the switch before going on** | Settles below 1 mA with and without the clock. The power model gives tens of µA for the core; the pads are not in the model, so the first good die sets the real figure. Still in current limit after the BU-006 time: off at once. | µA |
| BU-103 | Meter switch closed. Supply limit to the BU-011 figure plus 50 mA. Release `rst_n` at 10 MHz and read the sense resistor | Current rises: about 8 mA expected at typical silicon (8 mV), under 30 mA. No change at all means the clock or reset is not reaching the core. | mA |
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
| BU-305 | Power-cycle 5 times, with the full [power-off and power-on sequence](#protecting-the-chip) each time | `hi` every time | count |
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
| BU-513 | Reset soak, with OpenOCD running: `sw/bringup/soak.py --port … --cycles 40`. Each cycle goes back to the bootloader at a random moment, loads with read-back, boots and checks every line printed | `PASS: 40 of 40 cycles`. The Arty build did 40 of 40 with the script this one comes from |

BU-510 and BU-511 run in simulation as `jtag_load` in the `bringup` target.

## Stage 6: `first_light` and the pads

**Fixture A only: `first_light` drives all 20 pads.** Load it over the UART (`load_fw.py`) or over JTAG. When BU-605 is
done, pulse `rst_n` to turn the outputs off before touching the pads again.

| ID | Test | Pass | Record |
| --- | --- | --- | --- |
| BU-601 | Banner and echo | `UP`, then every byte sent comes back | — |
| BU-602 | `gpio_0` on a frequency counter | f<sub>clk</sub>/64: 156.25 kHz at 10 MHz | Hz |
| BU-603 | Each of `gpio_1` … `gpio_19` on the scope | f<sub>clk</sub>/2<sup>n+6</sup> on pad n. This proves each pad's output path and bond. | per pad |
| BU-604 | Edges on one pad with a ×10 probe (about 15 pF), `GPIO_SL` 0 then 1 | Record rise and fall; slow slew is visibly slower | ns |
| BU-605 | Output levels with 1 kΩ to VSS (read the pad's high level), then 1 kΩ to VDD (its low level). Power off to fit and to swap the resistor; load `first_light` again after each | Within 0.4 V of the rail at about 3 mA | V |

The input side and the pad controls need a debugger. Reset, stay in the bootloader, do the
[safe-state check](#protecting-the-chip), then write the GPIO registers at `0x8000_4000`:

| ID | Test | Pass |
| --- | --- | --- |
| BU-611 | `GPIO_IE` = `0xfffff`, all outputs off. Tie each pad high, then low, through 1 kΩ and read `GPIO_IN` (`0x8000_4004`) | The pad's bit follows, and no other bit moves. Proves every input path. |
| BU-612 | `GPIO_PU` (`0x8000_401c`) bit set, pad left open | `GPIO_IN` bit reads 1; a µA meter from the pad through 1 kΩ to VSS shows the pull-up current (tens of µA) |
| BU-613 | `GPIO_PD` (`0x8000_4020`) bit set, pad left open | Reads 0; pull-down current from VDD through 1 kΩ and the meter |
| BU-614 | `GPIO_IE` bit clear, pad tied high through 1 kΩ | Reads 0: the input buffer is off |
| BU-615 | The chip's fixed JTAG pulls: debugger down, JTAG buffers' outputs switched off, 10 MΩ meter on each pad. Switch them on again before attaching | `jtag_tck` low, `jtag_tms` and `jtag_tdi` high |

## Stage 7: firmware tests

```bash
sw/bringup/run_bench.py --port /dev/ttyUSB0 --die D01 --suite core --fixture A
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
| BU-706 | `loop` | B | `irq_sources` | All seven interrupt sources. The runner sends `A` and a break; it then asks you to press the `gpio_17` button. |
| BU-707 | `spim` | C | `spi_m`, `reset_inflight` | Over the PSRAM's tCEM at any clock: a functional check only. Must have passed on the Nexys first |
| BU-708 | `qspi` | D | `qspi`, `qspi_mem`, `qspi_xip`, `qspi_bench` | In spec only at 8.5 MHz or above. `qspi_bench` reports cycle counts: record them. |
| BU-709 | — | D | PSRAM boot: `FW_TEST=stdlib_mem build_fw.sh --link psram --baud 19231`, then `load_fw.py --psram` | `TEST_RESULT: PASS` from code running in the PSRAM |
| BU-710 | — | D | The PSRAM window from a debugger, after BU-709 with its program still loaded: halt, read 16 words at `0x8002_0000`, write and read back four words at `0x8002_4000` | The words read are the start of the image; the written ones come back. `qspi_dbg` checks the same in simulation, but it gives the debugger 200 ms, too short by hand |
| BU-711 | — | D, QSPI PMOD | Flash ID with a debugger, at the bootloader prompt: write `0x7f00` to `GPIO_ALTSEL` (`0x8000_400c`) and `0x7800` to both `GPIO_IE` (`0x8000_4018`) and `GPIO_SYNC_EN_N` (`0x8000_4014`: at this SCK the synchronisers would shift the data); write `0` to QSPI `CTRL` (`0x8000_5000`), then `0x009f001b` to `CMD` (`0x8000_5004`); read `DATA` (`0x8000_5010`). Then send the same `CMD` again and compare | Low three bytes `0x1840ef` on the PMOD used with the Nexys (Winbond, W25Q128). The published schematic names a -JVSIM part, whose middle byte may differ. All `00` or `ff`: wiring or chip select. **Both reads must be right.** On the Arty the first transaction after the pads switched to QSPI could be wrong, and nobody found out why. That board clocks its flash through the FPGA's configuration block, which neither the chip nor the Nexys does, so that is the suspect; a wrong first read on the Nexys would mean it is ours. Do it there ten times, with a reset before each |
| BU-712 | `pmod` | D, QSPI PMOD | `qspi_pmod` | Flash ID (it stops there if the part is not a W25Q128), write protection, erase with a check that the whole sector was cleared, program and read back, then the PSRAM on the same bus. **Erases the flash's 4 KiB sector at `0x3FF000`**; the Nexys raycaster's textures are in the first 192 KiB and are not touched. |

Not run on the bench: `gpio_echo` needs a pattern generator on pads 0–7 that follows the firmware's handshake, and
`gpio_sync` measures pad edges against the clock from inside the simulation. BU-603 and BU-611 cover the same pads.

## Stage 8: characterisation

Stages 1–7 say whether a die works. This stage measures how well, and how that varies from die to die. Do 8a on
every good die, and 8b to 8e on two or three.

**Limits.** Everything here stays inside the signed-off supply range, the 4 mA pad drive and 25–70 °C. The board must
have the input buffers and have passed BU-006 to BU-008. Nothing on this page looks for the point where a die breaks.
What was left out, and why, is [at the end of the stage](#left-out-to-protect-the-dies).

### 8a: speed and voltage

Fixture A, suite `core`. `sweep.py` runs the grid, prints the shmoo and names the first test to fail at each point:

```bash
sw/bringup/sweep.py --port /dev/ttyUSB0 --die D01 --fixture A --reset rts --volts 3.0,3.15,3.3,3.45 --mhz 8,9,10,11,12,13,14,15,16
```

It **never sets the supply**: you set each voltage by hand and type what the meter at the chip reads, and it refuses
anything outside 3.0–3.45 V. It refuses clocks outside 1–16 MHz. With `--psu` it reads a SCPI supply before and after each point and stops if the voltage
or current is out of bounds. With `--gen` it sets the generator's frequency only, checks it, and puts it back to 10 MHz
at the end or on Ctrl-C. Results are saved after every point; a test with no result is marked `INCOMPLETE`, not left out.

Always go back to 3.3 V and 10 MHz, and run `core` once more, before ending a session: a die that now fails there has
changed.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-801 | Highest clock at 3.3 V, room temperature. Start at 8 MHz, go up in 1 MHz steps until `core` fails, then narrow it in 0.2 MHz steps | At least 10 MHz. Timing analysis gives 10.7 MHz at the slow corner (125 °C, 3.0 V) and 13.3 MHz at typical | highest passing clock |
| BU-802 | Supply at 10 MHz: 3.0, 3.15, 3.3, 3.45 V | Passes at all four | pass or fail |
| BU-803 | Shmoo: the full grid above | Highest clock rises with voltage. A failure that does not move with the clock is hold or a fault, not setup | grid |
| BU-805 | What fails first, at the lowest failing clock of BU-801: repeat ten times, then run `mem_check.py` at that clock | The same test each time. `mem_check.py` clean points at the CPU, not the SRAMs. Compare with the worst paths in the layout's timing report | test, `FAIL` line, repeatability |

Typical and fast corners predict nearly the same clock (13.3 and 13.7 MHz), which suggests that a path with a fixed
allowance in the constraints, such as an assumed board delay, sets the number there. So a typical die may run
`core` faster than 13.3 MHz.

### 8b: power

Nothing connected but supply, clock, reset and the UART. Take the UART adapter off for the reset reading.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-811 | Current in reset at 0 Hz (clock stopped low), 1, 5 and 10 MHz | A straight line. The 0 Hz point is leakage, the slope is the ungated clock root and the pads | µA |
| BU-812 | Current running `power_modes` at 10 MHz, 3.3 V, across the sense resistor. Load it with `run_bench.py --port … --fixture A --hand power_modes`, then send `i` (waiting), `a` (ALU), `m` (multiply and divide), `r` (RAM reads), `w` (RAM writes) and `x` to end | Model: about 8 mA with default activity. `w` should be the highest or close to it, since it switches the SRAMs | mA per mode |
| BU-813 | BU-812's `i` and `w` at 1, 5 and 10 MHz | A straight line; the intercept matches BU-811 | mA |
| BU-814 | BU-812's `i` and `w` at 3.0, 3.3 and 3.45 V | Rises roughly with voltage | mA |
| BU-815 | `qspi_bench` on fixture D, from the sense resistor in the chip's own `VDD` branch. One supply for chip and PMOD | Our `VDD` only | mA |

Compare BU-812 with the power report, and use the highest figure to check the supply-current limits in the
layout's electromigration report.

### 8c: SRAM

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-821 | `mem_check.py --hold 60` at 3.0 and 3.45 V, at 10 MHz and at the highest clock of BU-801 | Passes at 10 MHz at both | pass or fail, and the bank and lane of any failure |
| BU-823 | The same at the temperatures of BU-851 | Passes | temperature |

A failure that is always the same bank and lane is one macro; failures across all eight are the supply or the logic.

### 8d: pads and interfaces

Use one pad of each kind on every die, and all pads on one die. Drive the registers with a debugger as in stage 6,
starting from the [safe-state check](#protecting-the-chip) for every pad.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-831 | Input thresholds: a 10 kΩ potentiometer between `VDD` and `VSS`, its wiper through 1 kΩ to the pad, `GPIO_IE` set for that pad only. Read `GPIO_IN` while turning it up, then down. Do not leave it at mid-level: a CMOS input draws current there. `GPIO_CS` 0 (CMOS), then 1 (Schmitt) | CMOS near half of `VDD`, the same both ways. Schmitt: the up threshold is above the down one | both thresholds, V |
| BU-832 | Output strength: pad high into 3.3 kΩ, then 1 kΩ, to VSS; pad low from the same to VDD | Within 0.4 V of the rail (3.3 mA at 1 kΩ) | V at each load |
| BU-833 | Pulls: the voltage across 1 kΩ from the pad to VSS with `GPIO_PU` set, and to VDD with `GPIO_PD` set | Tens of mV, which is tens of µA | µA |
| BU-834 | Leakage: `GPIO_IE`, pulls and output off; 1 MΩ from the pad to VDD, then to VSS. Measure across the resistor with a 10 MΩ or higher meter and allow for its loading | Close to 0 V (1 V is 1 µA) | V |
| BU-835 | Edges with 15 pF and 50 pF, `GPIO_SL` 0 and 1 | Compare with the pad library's figures | ns |
| BU-836 | UART tolerance at a 10 MHz clock: `run_bench.py --tests uart_echo --baud` at 19231 ± 1, 2, 3, 4 and 5% | Passes to at least ± 2% | widest passing range |
| BU-837 | SPI slave against an external host, through the board's buffers and with the host's outputs off until `VDD` is up. The chip runs `spi_s_host` (`run_bench.py --port … --fixture A --hand spi_s_host`), a Raspberry Pi runs `sw/bringup/spi_host.py` (wiring in its header): 0.1, 0.5, 1, 1.5, 2 and 2.5 MHz SCK at a 10 MHz clock | Passes to 1 MHz (f<sub>clk</sub>/10). The Arty build passed 5000 exchanges at 1 MHz and failed at 2 MHz | highest SCK |
| BU-838 | QSPI PSRAM and flash (`qspi` and `pmod` suites, fixture D) at 8.5, 9.83 and 10 MHz, 3.0–3.45 V | Passes | per point |
| BU-839 | TCK sweep (BU-509) at 1, 5 and 10 MHz clocks | Works at f<sub>clk</sub>/10 | highest TCK |

### 8e: temperature and time

One die only, after its other results are recorded. First get the ratings of the package or chip-on-board, the board's
parts and the PMOD, and stay inside the lowest.

| ID | Test | Expect | Record |
| --- | --- | --- | --- |
| BU-851 | BU-801, BU-802 and BU-811 at 25, 50 and 70 °C in a chamber. Change by 2 °C a minute or less, wait 15 minutes at each, and come back to 25 °C before opening it | 10 MHz passes at all three. Highest clock falls and leakage rises with heat | per temperature |
| BU-854 | Soak: `run_bench.py --port … --fixture A --suite core --reset rts --hours 8` at 10 MHz, 3.3 V, room temperature, with the supply's current and over-voltage trips on and someone within reach | No failure; the current does not drift | passes, failures, mA at the start and end |
| BU-855 | Repeat BU-801 and BU-811 on the first die after all other tests | Within 2% of the first readings | drift |

### Left out to protect the dies

| Not done | Why | What stands in for it |
| --- | --- | --- |
| `VDD` above 3.45 V | Too close to the 3.6 V sign-off limit once supply error and overshoot are added | Timing and hold sign-off at 3.6 V |
| `VDD` below 3.0 V, SRAM minimum voltage and data retention (BU-804, BU-822) | Every signal has to track the falling supply; one that does not feeds the chip through its pads. | None: below 3.0 V is simply not supported |
| −40 and 125 °C (BU-852), heat gun and freezer spray (BU-853) | Package and board ratings, uncontrolled ramps, condensation | Timing sign-off at both corners |
| Loads below 1 kΩ | Above the pads' 4 mA drive | The pad library's models |
| Separate supplies for the chip and the PMOD | One can power the other through the signals | The sense resistor (BU-815) |
| Shortest reset pulse (BU-840) | Needs a generator driving `rst_n` against the supervisor | The reset tests in simulation |

### Across dies

Test at least five dies if that many arrive, and report how many you had: five show the size of the spread, not a
yield. Do not leave out the bad ones.

| Measurement | Die 1 | Die 2 | Die 3 | Die 4 | Die 5 | Min | Median | Max |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Stages 1–7 passed | | | | | | | | |
| BU-801 highest clock at 3.3 V, MHz | | | | | | | | |
| BU-811 leakage, µA | | | | | | | | |
| BU-812 `i` and `w`, mA | | | | | | | | |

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
| Supply voltage at the chip, current limit and over-voltage trip, clock source and frequency | |
| Stage 0 passed on this board: BU-001 to BU-011; the BU-011 current | |
| Times switched off for a [stop condition](#protecting-the-chip), and the cause | |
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
- Never change a fixture with the power on, and never run `first_light` or `gpio_regs` with anything but fixture A.
- Every output is 4 mA: an LED needs a transistor or 2 mA or less.
- A wrong result at every clock points at hold or a fault; one that goes away at a slower clock points at setup.
