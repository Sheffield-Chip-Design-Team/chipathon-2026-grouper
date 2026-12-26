---
title: "Lauterbach TRACE32"
---

How to use the Lauterbach set (PowerDebug X51, LA-3507; CombiProbe 2 for MIPI20T-HS, LA-3080; RISC-V 32-bit debug
licence, LA-2540A) on a GrouperSoC die. It is an alternative to the FT2232H and OpenOCD in [Bench bring-up](bring-up.md), for
the same four JTAG pads. The test numbers refer to the [bring-up test plan](bring-up-plan.md).

::: {.callout-warning}
The scripts in `sw/bringup/trace32/` have **not been run on hardware**. TRACE32's instruction set simulator
(R.2026.09, 25 December 2026) runs them without an error, except for the `JTAG.PIN` lines of `grouper.cmm SRST`, a
command it does not have, and the `Prepare` step of `first_contact.cmm`, where it has no memory access. That checks
the commands and the flow of the scripts, not JTAG, resets or the bank switch: the simulator does not model the chip.
Without a licence the simulator stops taking script commands 50 commands after the first `Step` or `Go` ("Command
quota exhausted"). A connected PowerDebug can license it: `PBI=*SIM` and `USB` in the configuration file
([Lauterbach's page](https://support.lauterbach.com/kb/articles/trace32-simulator-license)). The JTAG sequence that `load_ram.cmm` relies on does run on the RTL (`jtag_load` in the `bringup`
simulation target), driven by the testbench rather than by TRACE32. Run them on the
[FPGA stand-in](bring-up-plan.md#fpga-rehearsal) before a die, one line at a time.
:::

## Is it useful here?

| Part | Use on this chip |
| --- | --- |
| PowerDebug X51 + LA-2540A | **Yes.** Hazard3 has a standard RISC-V debug module (0.13.2) behind a standard JTAG DTM, which is what the RISC-V debugger expects. Lauterbach lists Hazard3 as a supported core, with the X51 and CombiProbe 2 among its tool configurations. |
| CombiProbe 2, as the debug probe | **Yes.** It carries JTAG at 1.2–5.0 V, so the 3.3 V pads are in range. The MIPI20T-HS whisker also fits a 10-pin MIPI10 header, and Lauterbach lists the LA-2730 converter to a 20-pin 0.1″ header as included with it. |
| CombiProbe 2, trace | **No.** Its RISC-V trace is Nexus through a pin interface block. This chip has no trace encoder and no trace pins, so there is no program trace or trace-based profiling. The extra trace licence (LA-2767X) is not worth buying for this chip. |

What it adds over OpenOCD and GDB:

- **A second, independent way in.** Loading and starting a program over JTAG needs no UART (BU-510), and the RAM
  test over the system bus needs neither the UART nor the CPU's own bus accesses. That separates a UART fault from a
  CPU or memory fault.
- **Memory and registers while the hart runs,** through the debug module's system bus access
  (`SYStem.MemAccess SB`): watch `GPIO_IN`, a QSPI status or a variable without halting. This is what the pad input
  tests BU-611 to BU-614 use.
- **Source-level debugging** of the test firmware from its ELF, with both hardware triggers available for code in
  the ROM.
- **Scripts.** PRACTICE scripts make each JTAG check repeatable from die to die, and TRACE32's remote API can drive
  the same commands from Python if the bench runner should use JTAG loads later.

What to check first, because Lauterbach's pages and manual do not settle it:

- **CPU name.** The scripts use the generic `RV32`, which leaves all the configuration to them. Lauterbach lists
  Hazard3 for the RP2350, and R.2026.09 also has a one-core entry, `RP-HAZARD3`. In the simulator that sets the same
  `SYStem` options as `RV32`, so it is the second one to try, on the FPGA. Neither is documented for a core with 16
  registers. Do not pick an RP2350 or RP2354 entry: that chip
  also has Hazard3 cores, but its debug module sits behind an Arm debug port and its cores have x0–x31, so its
  preset does not fit this chip.
- **RV32E.** The manual lists no RV32E setting. Hazard3 here has x0–x15 only, so reads of x16–x31 will fail or
  return nothing. Expect errors or blanks for those rows in the Register window; if TRACE32 will not attach
  because of them, ask Lauterbach support (send the `SYStem.state` window).
- **Try it on an FPGA first.** The `trace32` build for the Nexys 4 DDR brings the SoC's own JTAG pins out for the
  probe; `fpga/TRACE32.md` has the wiring and the steps.
- **CSR access.** Hazard3 answers an abstract CSR command with `cmderr` 2 (not supported); CSRs are reached through
  the program buffer. OpenOCD falls back by itself. TRACE32 should, but it has not been seen to.
- **TCK.** TRACE32's default is 10 MHz, which is too fast for the crossing into the 10 MHz core clock. The scripts
  set 1 MHz, and `first_contact.cmm` starts at 100 kHz.

## Wiring

MIPI20T (and MIPI10) pins, from Lauterbach's pinout for the MIPI20T-HS whisker:

| Pin | Signal | Connect to |
| --- | --- | --- |
| 1 | VREF-DEBUG | the 3.3 V pad supply (the probe senses it; it does not power the board) |
| 2 | TMS | `jtag_tms` |
| 4 | TCK | `jtag_tck` |
| 6 | TDO | `jtag_tdo` |
| 8 | TDI | `jtag_tdi` |
| 10 | RESET- | optional: the board's reset supervisor (see below) |
| 3, 5, 9 and the other odd pins | GND | `VSS` |
| 7 | key (GND) | — |

- The pads already have the pulls Lauterbach asks for: `jtag_tck` down, `jtag_tms` and `jtag_tdi` up. They are
  behind the test board's input buffers, though, so the board needs the same pulls (100 kΩ) at the buffers' inputs: with no
  probe plugged in, a floating TCK would clock the debug module.
- `jtag_tdo` is a 4 mA output. Keep the cable short and put the header close to the package.
- There is no TRST pin on the chip or on this connector.
- **Plug the probe in and take it out with the board's power off**, and start TRACE32 before switching the board on.
  Leave it at `SYStem.Down` until `rst_n` is released.
  The four signals go through the board's [input buffers](bring-up-plan.md#test-board), so that the probe cannot feed an
  unpowered chip.
- **RESET- is worth wiring**, to the reset supervisor's manual-reset input beside the push button. With it, `DO grouper.cmm SRST` puts the chip back in the bootloader from the
  debugger, which every test that checks reset values needs. `rst_n` also resets the TAP, so `SYStem.Up`
  with `ResetMode SRST` cannot stop this chip: its halt request is lost. The script pulses the pin, waits a second for the reset supervisor and connects again. Without the wire, press the button and attach again.

## Scripts

In `sw/bringup/trace32/`. Start TRACE32 for RISC-V (`t32mriscv`), then:

| Script | What it does | Plan tests |
| --- | --- | --- |
| `first_contact.cmm` | For a new die, one line at a time: scan the chain, read the ROM and both RAM banks through the system bus without touching the hart, then attach, halt, read registers and CSRs, step, resume, and raise TCK. | BU-501 to BU-509 |
| `grouper.cmm` | The normal start. `DO grouper.cmm` attaches without disturbing the chip. `UP` resets the hart only and stops it at 0. `SRST` pulses `rst_n` through RESET-. A second argument sets TCK. | — |
| `mem_test.cmm` | RAM test of both banks through the system bus, at the bootloader prompt. | BU-402 by a second route |
| `load_ram.cmm <elf>` | From the bootloader: switches the banks over JTAG, loads the ELF with verify and leaves the hart stopped at address 0 with symbols loaded. `Go` runs it. | BU-510 |

A session for one firmware test:

```text
DO grouper.cmm SRST
DO load_ram.cmm ~~/build/bench/D01_<time>/uart_irq.elf
Break.Set main
Go
```

`run_bench.py` leaves each test's ELF next to its log, so the image under the debugger is the one the runner loaded.
Watch the UART in a terminal at f<sub>clk</sub>/520 baud as usual.

## Things that behave differently on this chip

- **Reset methods.** `SYStem.Option.ResetMode HartRST` and `NDMRST` reset the CPU only. The bank switch and every
  peripheral keep their state, so after a bank switch they restart the RAM image, not the bootloader. Only `rst_n`
  (`SRST` with the wire, or the button) resets everything. The default method is `SRST`, which
  does not work here with or without the wire (above), so `grouper.cmm` selects `HartRST`.
- **Bank switch from the debugger.** The register at `0x7fff_fffc` can be read and written through the system bus:
  bit 0 is 0 with the ROM at address 0 and 1 with the RAM there. Writing it also resets the CPU. Writing 0 brings
  the bootloader back without `rst_n` (BU-511).
  **Write it only as `SB:0x7ffffffc`.** Through the CPU (a plain or `D:` address with the hart stopped) the write
  leaves the debug module busy; [known issues](../system/known-issues.md#jtag-a-bank-switch-written-by-the-cpu-leaves-the-debug-module-busy)
  has the recovery.
- **Breakpoints.** Software breakpoints work in RAM. In the ROM use on-chip ones (`Break.Set <addr> /Onchip`);
  there are two triggers, shared between program and data breakpoints.
- **Registers with read side effects.** UART `RXDATA` (`0x8000_300c`) pops the receive FIFO and a UART `STATUS`
  read clears the error flags. Do not leave a memory window open on them, running or halted.
- **PSRAM window.** `0x8002_0000` reads and writes go to the PSRAM through the QSPI once firmware has put it in
  QPI mode. A memory window there generates QSPI traffic on every refresh.
- **`dmihardreset`.** Do not use it mid-session
  ([known issues](../system/known-issues.md#jtag-dmihardreset-can-repeat-the-interrupted-dmi-access)).

## Sources

- Lauterbach, *RISC-V Debugger and Trace* (`debugger_riscv.pdf`): <https://repo.lauterbach.com/pdfnew/debugger_riscv.pdf>
- Lauterbach, supported core Hazard3: <https://www.lauterbach.com/supported-platforms/chips/hazard3>
- Lauterbach, target pinout of the MIPI20T-HS whisker: <https://repo.lauterbach.com/adwhisker_mipi20t-hs.html>
- Lauterbach, CombiProbe 2 for RISC-V: <https://www.lauterbach.com/cob_riscv.html>
