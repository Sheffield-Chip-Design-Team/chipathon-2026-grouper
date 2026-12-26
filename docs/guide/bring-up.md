---
title: "Bench bring-up"
---

How to bring up a GrouperSoC die on the bench. Each step depends only on the ones before it. If a step fails, the
table at the end says which part of the chip is suspect. Everything here has been run against the RTL model
(`fusesoc run --target=bringup sharc:soc_ip:grouper_soc_directed`, [below](#rehearse-it-in-simulation)).

The [bring-up test plan](bring-up-plan.md) turns these steps into numbered tests with pass criteria, board
fixtures and a record sheet. [Lauterbach TRACE32](lauterbach.md) covers the JTAG steps on a PowerDebug.

Check first which layout was fabricated. This page describes `ace_hz_rh4c` (`final/` on `main` and
`dev` from 22 December 2026): seven interrupts, the register SPI slave, the QSPI memory window. Its GDS is
`final/gds/grouper_soc_chip_core.gds`, SHA-256 `069117687c490474…` (the full hash is in
`reports/ace_hz_rh4c_21_12_2026/NOTES.md`). `ace_hz_em_signoff7` (`final/` on `main` from 19 to 22 December,
SHA-256 `1861aff2cf1d923e…`) has the same RTL, ROM, pins and power network; firmware and the board are the same for both. The organisers' v8-10 die, which has
no fab DRC errors, carries `ace_hz_em_signoff7`; we have asked them to replace it with rh4c. Older integrations carry
`ace_hz_qspi4_signoff` (v8-9: two interrupts, no SPI slave), `ace_hz_hzfix_signoff` or
`ace_hz_int_signoff`; [Known issues](../system/known-issues.md) lists what
firmware has to do differently on those.

## What you need

| Item | Pads | Notes |
| --- | --- | --- |
| Clock source, 10 MHz or slower | `clk` (Schmitt input) | See [clock and baud](#clock-and-baud). |
| Reset push button, active low | `rst_n` (Schmitt input) | Asynchronous. The release is sequenced on chip. |
| 3.3 V USB-UART that takes any baud rate (FTDI, CP2102N) | `uart_tx` (out), `uart_rx` (in) | 8N1. The baud follows the clock. |
| JTAG adapter: an FT2232H with OpenOCD, or the [Lauterbach](lauterbach.md) PowerDebug and CombiProbe 2 | `jtag_tck`, `jtag_tms`, `jtag_tdi` (in), `jtag_tdo` (out) | No TRST and no SRST pins. |
| Frequency counter or scope, an LED on `gpio_19` | `gpio_0`, `gpio_19` | For `first_light`. |
| Later: APS6404L PSRAM on `gpio_4`–`gpio_7` (SPI master) | `gpio_4`–`gpio_7` | SPI master test. |
| Later: 1 kΩ links for the SPI slave and GPIO interrupt tests, with the PSRAM off pads 4–7 | `gpio_4`→`gpio_0`, `gpio_5`→`gpio_1`, `gpio_6`→`gpio_2`, `gpio_3`→`gpio_7`, `gpio_15`→`gpio_16`, `gpio_17` | `spi_s_loop`, `irq_sources`: the chip's SPI master drives its own slave. The PSRAM would share `SS` and `MISO`. |
| Later: an external SPI host (another board) | SS `gpio_0`, SCK `gpio_1`, MOSI `gpio_2`, MISO `gpio_3`, ATTN `gpio_15` | Mode 0, `SCK` ≤ f<sub>clk</sub>/10; timing in [the SPI slave page](../blocks/spi_s/index.md). |
| Later: QSPI devices: APS6404L PSRAM on `CE_N[0]`, optional N25Q032A NOR on `CE_N[1]` | SCK `gpio_8`, `CE_N[0]` `gpio_9`, `CE_N[1]` `gpio_10`, SIO0–3 `gpio_11`–`gpio_14` | QSPI tests. Pull-ups on `gpio_9` and `gpio_10` (see below). |
| Bench supply with a current readout | `VDD`, `VSS` | 3.3 V core. See [the board](#the-board) for decoupling. |

Every GPIO register resets to 0, so after reset every GPIO pad has its output and its input buffer off. Nothing drives
the GPIO pads until firmware enables them. So fit pull-ups on the QSPI chip selects, `gpio_9` and `gpio_10`: the
APS6404L needs CE# high from power-up (datasheet section 8.4), and a NOR whose select floats could drive the SIO lines
while the PSRAM is read. Firmware should route `gpio_10` to the QSPI even when only the PSRAM is used, so that the
controller holds it high.

## The board

These follow from the layout and the pad tie-offs in `hw/pd/grouper_soc_chip_core.sv`:

- **Drive `clk` and `rst_n` from the board at all times.** Neither pad has a pull-up or pull-down enabled, so a
  floating `rst_n` leaves the chip in an undefined reset state and a floating `clk` can oscillate on noise.
- **`uart_rx` also has no pull.** Keep the USB-UART connected, or fit a pull-up, so a floating line does not
  look like a stream of break characters.
- **JTAG inputs have pulls:** `jtag_tck` is pulled down, `jtag_tms` and `jtag_tdi` up, so the TAP sits in
  Test-Logic-Reset with no adapter attached. There is no TRST pin: the TAP is reset with the SoC by `rst_n`,
  so pulsing `rst_n` also drops the debugger's connection.
- **Every output pad is fixed at the weakest drive (4 mA, `PDRV` = 0).** That includes `uart_tx`, `jtag_tdo`
  and every GPIO. Drive an LED through a transistor, or at 2 mA or less. Keep traces to the PSRAM short: the
  QSPI clock and data pads were timed with up to 20 pF on each.
- **Decoupling.** The core's supply enters the macro through six VDD and six VSS fingers on its west edge. The
  power analysis assumes an ideal supply at those fingers (no package inductance): place 100 nF plus 10 µF at
  the package's core-supply pins, on the chip's side of any sense resistor or meter. With every register toggling, the dynamic model peaks at about 0.6 A for
  under 10 ns each clock edge (`reports/ace_hz_em_signoff7_19_12_2026/NOTES.md`, dynamic IR).
- **GPIO slew.** `GPIO_SL` (offset `0x28`) selects the slow edge per pad. Leave it at 0 (fast) for the QSPI and
  SPI master pads; the QSPI timing assumed the slow edge only as a worst case.

## Clock and baud

The ROM bootloader's UART divider is fixed at synthesis. One bit is 520 clocks, so **baud = f<sub>clk</sub> / 520**.

| f<sub>clk</sub> | Baud to set on the host | Notes |
| --- | --- | --- |
| 10 MHz | 19231 | Sign-off frequency. Most adapters accept 19200 (0.16% off). |
| 9.8304 MHz | 18905 | Crystal value. PSRAM within tCEM (needs ≥ 8.5 MHz). |
| 8 MHz | 15385 | First fallback. PSRAM tests out of spec (tCEM). |
| 4 MHz | 7692 |  |
| 1 MHz | 1923 | Last resort: hold and setup are both comfortable |

- **Setup.** At 10 MHz the slow corner (125 °C, 3.0 V) has +6.82 ns of slack with sign-off's ±5% derate, and
  +1.75 ns even at a 10% derate. At typical silicon (25 °C, 3.3 V) there is +25.0 ns. So 10 MHz should work with
  margin (the slow-corner limit is about 10.7 MHz; typical silicon reaches about 13 MHz). Setup failures go away when the clock is slowed
  (`reports/ace_hz_rh4c_21_12_2026/NOTES.md`).
- **Hold.** Hold does not depend on the clock: slowing down does not fix a hold failure. It is clean at every corner
  (+0.33 ns at the fast corner), still +0.09 ns at a 10% derate, and stays positive under up to twice the
  modelled supply droop. If a chip misbehaves the same way at every frequency, suspect hold (or a fault) rather than
  setup.
- **PSRAM.** The QSPI controller holds the PSRAM's CE# low for up to 68 clocks. The APS6404L allows 8 µs (tCEM), so
  that is met at 8.5 MHz and above. Below 8.5 MHz a PSRAM test can pass and still be out of spec. Treat QSPI PSRAM results
  at a slower clock as a connectivity check only ([tCEM](../blocks/qspi/index.md#tcem-psram-timing-rules)). The SPI
  master on pads 4–7 exceeds tCEM at any clock (single-bit, so every transfer with data takes at least 8 µs).
- **JTAG.** Keep TCK at or below f<sub>clk</sub>/10. `grouper.cfg` uses 1 MHz; lower it with the clock
  (`-c "set ::GROUPER_TCK_KHZ 400"` before `-f grouper.cfg`). Never go above 10 MHz, whatever the core clock:
  sign-off timed `jtag_tck` as a 100 ns clock.

## Steps

### 1. Power, then the current in reset

Read [Protecting the chip](bring-up-plan.md#protecting-the-chip) first: the limits, the power-on order and when to switch
off. Connect nothing that drives a pad before `VDD` is up. Hold `rst_n` low and apply power. In reset the reset controller stops the SoC clock, so the current is leakage plus
the pads and the ungated clock root: tens of µA in the core. Then release reset. At 10 MHz, the model with default
switching activity gives about 25 mW (7.7 mA at 3.3 V) at typical silicon and 30 mW at the fast corner, pads
excluded; with every register toggling it is about 27 mA. More than about 30 mA, or a current that does not
change when reset is released, means switch off and look for a short.

### 2. Clock and reset

Probe `clk` at the pad. On release, the controller restarts the clock 8 cycles after the synchronised reset. Nothing
can be seen of this from outside, except that step 3 works.

### 3. Boot banner: the first sign of life

`uart_tx` idles high from reset. About 2 ms after `rst_n` rises, the bootloader prints `hi\n`:

```bash
python3 -m serial.tools.miniterm /dev/ttyUSB0 19231
```

Send a newline: it is echoed back. This proves the clock, the reset sequence, the CPU fetching from the ROM, the AHB
fabric and the UART, all at once.

Wait for each reply before sending the next command, and in particular before `B`: a program that starts while the
ROM's last reply is still leaving can emit one stray `0x00` when it re-initialises the UART
([known issues](../system/known-issues.md#uart-a-tx-flush-can-send-0x00)). `load_fw.py` already waits, and
`init_uart()` in the driver now waits for the transmitter to go idle before it flushes.

### 4. ROM and RAM through the bootloader

[The protocol](../software/bootloader.md) can read any address. Do these three checks:

`R`, `W` and `B` are **binary**: one command byte, then 4-byte big-endian fields (`R addr count`, `W addr count
words…`). Do not type them in a terminal. The bootloader would read the ASCII as a huge address and count, and
stream garbage until reset; a stray `B` reboots into whatever is in RAM. Use Python:

```python
import serial, struct
s = serial.Serial("/dev/ttyUSB0", 19231, timeout=30)   # 8 KiB each way is ~4 s at this baud
s.write(b"R" + struct.pack(">II", 0x0, 4)); print(s.read(16).hex(" ", 4))

# RAM: every word except the top 16 bytes, which hold the bootloader's own stack
n = (0x2000 - 16) // 4
words = [(0xA5A5A5A5 ^ (i * 0x01010101)) & 0xFFFFFFFF for i in range(n)]
data = b"".join(struct.pack(">I", w) for w in words)
s.write(b"W" + struct.pack(">II", 0x4000_0000, n) + data)
s.write(b"R" + struct.pack(">II", 0x4000_0000, n)); assert s.read(4 * n) == data
```

- The ROM read returns the first words `40001197 80018193 40002117 fe810113` (`sw/boot/boot.hex`).
- The RAM pattern covers 0x4000_0000–0x4000_1fef: both banks and every byte lane. That is the RAM before the bank
  switch. Leave 0x4000_1ff0–0x4000_1fff alone while the bootloader runs.
- Try a few addresses with walking ones and zeros.

`load_fw.py` reads back every block it writes, so step 6 repeats this check for each image it loads.

### 5. JTAG

The TAP is held in reset with the SoC, so JTAG works only once `rst_n` is high. It doesn't need the CPU to be running.

```bash
openocd -f interface/ftdi/<adapter>.cfg -f sw/bringup/openocd/grouper.cfg \
    -c init -c "scan_chain" -c halt -c "reg pc" -c "mdw 0x0 4" -c resume -c shutdown
```

Expected:

- `scan_chain` shows IDCODE `0x00000067`, with an IR length of 5.
- `halt` succeeds, and `pc` is in the ROM (0x0–0x3ff) while the bootloader waits.
- `mdw 0x0 4` shows the same words as step 4. Memory goes through the debug module's system bus access, which works
  without halting.

If the IDCODE reads back as all ones or all zeros, check TDO, the adapter's I/O voltage and TCK speed. Reading the
IDCODE involves only the TAP, so it works even with a dead CPU.

There is no SRST pin. OpenOCD's `reset` uses the debug module's ndmreset, which resets the CPU but keeps the bank
switch and the peripherals. So after a bank switch, `reset` restarts the image in RAM, not the bootloader; pulse
`rst_n` to get back to the bootloader. The debugger can also clear the bank switch itself: `mww 0x7ffffffc 0`
swaps the ROM back in and resets the CPU, and the bootloader greets again (peripherals keep their state).

**GDB.** With OpenOCD running (leave out the `shutdown`), attach from another terminal:

```bash
riscv-none-elf-gdb sw/bringup/build/first_light.elf -ex "target extended-remote :3333"
```

`load`, breakpoints (software, in RAM; two hardware triggers are also available), `stepi`, and register and
memory reads all work. OpenOCD leaves the hart halted when GDB detaches, which looks like a dead chip. `grouper.cfg`
asks it to resume on detach, but that is untested; to be sure, run `monitor resume` before `detach`, as
`test_bringup.gdb` does against the RTL.

### 6. `first_light`

```bash
sw/bringup/build.sh
python sw/scripts/load_fw.py --port /dev/ttyUSB0 --baud 19231 sw/bringup/build/first_light.bin
```

The program is 120 bytes. It uses no stack and no data, only the UART and the GPIO block.

- It prints `UP`.
- It turns on every GPIO output, with `gpio_n` = bit n+5 of `mcycle`. So `gpio_n` runs at
  f<sub>clk</sub>/2<sup>n+6</sup>:
  - `gpio_0` reads f<sub>clk</sub>/64, 156.25 kHz at 10 MHz, on a frequency counter. This measures the core clock
    from inside the chip. A single period jitters by one loop pass; the average is exact.
  - `gpio_19` blinks an LED at about 0.3 Hz.
- It echoes every byte it receives.

It drives every pad, so run it with **nothing connected** to the GPIO pads: no SPI host, no links between pads, no
memories. The outputs stay on until `rst_n`: pulse it, then power off, before connecting anything.

A wrong `gpio_0` frequency means the clock reaching the core is not the clock you think it is.

### 7. Firmware tests

Build each test with `FW_TEST=<name> sw/scripts/build_fw.sh --link ram --baud 19231`, then load it with
`load_fw.py`. Always build with 19231, whatever the clock: the firmware works its UART divider out for a 10 MHz
clock (`SYS_CLK_HZ`), and 19231 gives 520 clocks per bit, the same as the ROM. The baud on the wire is then
f<sub>clk</sub>/520 for the bootloader and the test alike. Building with the slower baud of a slower clock gives a
third rate (at 8 MHz, `--baud 15385` comes out at 12346).

`sw/bringup/run_bench.py` does the build, load, host input and verdict for each test and logs the transcripts; the
[test plan](bring-up-plan.md#stage-7-firmware-tests) lists its suites and the board fixture each needs. `gpio_regs`
expects pads 8–15 to read 0 with their outputs off, so it needs pull-downs there and no PSRAM pull-ups.

Run them in this order, each needing only what the earlier ones proved:

1. `hello_world`
2. `uart_echo`, `uart_irq` (interrupts)
3. `gpio_regs`, with pads 8–15 free: it drives them
4. `stdlib_*`, `fibonnaci` (the M extension)
5. `spi_m` (PSRAM on pads 4–7; over tCEM at any clock, see [Clock and baud](#clock-and-baud))
6. `qspi` (PSRAM on `CE_N[0]`, pads 8–14; at 8.5 MHz or above for an in-spec result). On a build with the QSPI memory window (`work/qspi-tapeout`), then
   `qspi_mem`, `qspi_xip` and `qspi_dbg`, and booting from the PSRAM with `load_fw.py --psram`
7. `spi_s_loop`, then `irq_sources` (every interrupt source), with the PSRAM removed and the SPI slave links fitted,
   1 kΩ each, with the power off.
   When `irq_sources` prints `irq_sources: send`, send `A`, then a byte with a frame error (a break, or `U` at a slower
   baud), then pull `gpio_17` high through 1 kΩ, in that order and at your own pace (the test waits for `gpio_17` with no timeout):
   it needs a UART byte, a UART error and a GPIO edge from outside.

## When a step fails

| Symptom | Suspect | Next check |
| --- | --- | --- |
| Current large and the same in and out of reset | Short or a pad-ring fault | Switch off. Check the board and fixture with the die out before powering any die again |
| `uart_tx` not high after reset | Pad ring or UART pad wiring | Probe the pad. Try JTAG (step 5): it needs only the TAP. |
| `uart_tx` high, no `hi` | Clock, reset sequence, CPU or ROM | JTAG `halt`; `reg pc`. Try a slower clock. |
| Garbled characters | Baud ≠ f<sub>clk</sub>/520 | Measure `clk`; set the host baud from the table |
| `hi` but RAM read-back differs | SRAM macro or `ram_ss` | Narrow it to a bank (`0x4000_0000` vs `0x4000_1000`) and a byte lane |
| IDCODE wrong | TDO pad, adapter I/O voltage, TCK too fast | `adapter speed 100` |
| `halt` times out, IDCODE right | DMI crossing into the 10 MHz domain | Slower TCK; `dtmcs` read via `riscv dmi_read` |
| Works at 4 MHz, not at 10 MHz | Setup | Find the highest clean frequency; compare with STA's 10 MHz |
| Wrong at every frequency | Hold, or a fault | JTAG system-bus reads of peripheral registers to narrow it to a block |

## Rehearse it in simulation

`hw/tb/top/test_bringup.py` runs on the RTL:

- `guide_rw` runs the step-4 Python snippet from this page, unedited, against the ROM bootloader. Keep that snippet
  runnable: the test extracts it from here.
- `first_light` is loaded the way `load_fw.py` does it. The test checks the banner, the `gpio_0` and `gpio_3`
  frequencies and the echo.
- `openocd` runs real OpenOCD with `sw/bringup/openocd/grouper.cfg` against the model, through
  `hw/tb/tb_utils/remote_bitbang.py` (`sim.cfg`). It runs examine, halt, a register read, a memory read and write over
  the system bus, and resume. It is skipped if `openocd` is not on PATH.
- `jtag_load` starts `first_light` with JTAG alone, as `sw/bringup/trace32/load_ram.cmm` does: it halts the hart in
  the ROM, writes the bank switch register through the system bus, loads the image the same way and resumes. Then it
  writes 0 to the bank switch and checks that the bootloader greets again, with no `rst_n` pulse.

```bash
FUSESOC_REPO_ROOT=$PWD PYTHONPATH=$PWD CROSS=riscv-none-elf- \
    fusesoc --cores-root . run --no-export --target=bringup sharc:soc_ip:grouper_soc_directed
git checkout -- sw/boot    # the build_bootloader hook rewrites the committed ROM image for 625000 baud
```

`run_chip_core_gl.py --jtag` runs the same debug operations on the gate-level netlist (`test_hazard3_gl.py`):
zero-delay, or with `--sdf`. These run on the ROM bootloader, so no image is loaded at the ROM's 19200 baud. The
operations are halt, a GPR read, a CSR read through the program buffer, system-bus access to both RAM banks and to
GPIO, hart reset, ndmreset and dmihardreset (with no DMI access in flight; for one in flight, see
[known issues](../system/known-issues.md#jtag-dmihardreset-can-repeat-the-interrupted-dmi-access)).

Hazard3's abstract commands reach GPRs only. CSRs such as `dpc` go through the program buffer (`Jtag.read_csr`). A
CSR abstract command fails with `cmderr` 2 and leaves `data0` unchanged.
