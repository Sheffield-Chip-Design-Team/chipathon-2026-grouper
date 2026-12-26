---
title: "Known issues"
---

Status on 24 December 2026. Issue numbers refer to the GitHub tracker.

## Which chip these pages describe

`final/` on `main` and `dev` is `ace_hz_rh4c` (`reports/ace_hz_rh4c_21_12_2026/NOTES.md`), merged on 22 December:
`ace_hz_em_signoff7`'s RTL and power network, re-hardened to cut the max-slew and max-cap violations. From 19 to
22 December `main` held `ace_hz_em_signoff7` (`reports/ace_hz_em_signoff7_19_12_2026/NOTES.md`): the seven interrupts, the register SPI slave,
QSPI and the SPI master fixes, re-hardened with the twelve-finger supply and SRAM edge straps for EM (#57). Both use
the RTL of `ace_hz_irqspis_signoff` plus the later SPI slave fixes (`hw/rtl` as of `0fd0f71`). The organisers' last
integration of A12 that we have seen (v8-10, file dated 22 December) holds `ace_hz_em_signoff7`, and the fab's DRC found no
errors on that die. We asked them on 24 December to replace it with `ace_hz_rh4c`, or to keep signoff7 if rh4c shows fab
errors or there is no time for another run. v8-9 (18 December) held the earlier `ace_hz_qspi4_signoff` layout
(`55aa083`), which `main` carried that evening; v8-8 (17 December) held `ace_hz_hzfix_signoff`
(`reports/ace_hz_hzfix_15_12_2026/NOTES.md`; [Physical status](../blocks/chip_core/index.md#physical-status)).
`ace_hz_qspi4_signoff` has only the two UART interrupts and no SPI slave. Confirm which GDS was fabricated before
trusting these pages.

Open physical items on `ace_hz_rh4c`, none of which changes how firmware works:

- Metal4, Metal5 and MetalTop density are below the rule (M4.4, M5.4, MT.3, and DCF.1a ×4 in the full deck); the
  organisers' die-level fill has to cover it (#58). It did for signoff7: v8-10 has no fab DRC errors.
- The fab's DRC has not run on `ace_hz_rh4c` itself. The SRAM macros' Nwell tap fix (LU.4c, #59) is confirmed: v8-9, with
  the macro from before the fix, had 14 `LU.4c_LV` edges in A12, and v8-10, with signoff7's fixed macro, has none. rh4c has
  the same macros in the same eight positions
  ([report](../../reports/fab_drc_lu4c_17_12_2026/NOTES.md#v8-10-fab-run-24-dec-2026)).
- 88 max-slew and 231 max-capacitance entries remain against the design rules (3 ns, 0.2 pF) and are waived (#49);
  signoff7 had 751 and 423. Every pin is inside its library limit: the worst slew is 3.95 ns of the library's
  15.6 ns, and the largest load, 0.746 pF on a `clkbuf_20` driving SRAM clock pins, is 0.19 of its limit.
- Hold under supply droop is bounded to 2× the modelled droop (worst +0.221 ns); at 3× the cell supply leaves the
  characterised range.

The RTL is the reference: where a page and `hw/rtl/` disagree, the page is
wrong.

## The earlier candidate, `ace_hz_int_signoff`

Until the incremental update was merged on 15 December 2026, `final/` on `main` held kingmohd's `ace_hz_int_signoff`,
built from the RTL of `work/tapeout-int` (`reports/ace_hz_int_15_12_2026/`). That RTL differs from the current one in
five commits. They are recorded here in case that layout is ever used.

### Firmware differences

| Block | In `ace_hz_int_signoff` | What firmware must do there | Fixed by |
| --- | --- | --- | --- |
| UART `CTRL` (`L1`) | A write is taken only if it covers byte lane 0, and then it loads **every** field from `HWDATA`. A byte or halfword write to `CTRL` clobbers `CLK_DIV`; a write that misses lane 0 does nothing. | Write `CTRL` with a 32-bit store only. | `55fc6e9`, [`L1`](../blocks/uart/spec.md#known-limitations) |
| UART RX overrun (`L3`) | A byte that arrives while `RX_FULL` is set overwrites the **oldest unread** byte, `rx_irq` still pulses, and nothing records it. There is no `STATUS.RX_OVERRUN` (bit 7 reads 0). | Drain the RX FIFO before it fills: it is 4 bytes deep, about 4 character times. | `8600931`, [`GRPR-UART-031`](../blocks/uart/spec.md#GRPR-UART-031) |
| SPI master `CTRL` and `CMD` (SPIM-ISSUE-033) | Same pattern as UART `L1`: a write is taken only if it covers byte lane 0, and then loads every field from `HWDATA`. | Write `CTRL` and `CMD` with 32-bit stores only. | `e118fa2`, [`GRPR-SPIM-026`](../blocks/spi_m/spec.md#GRPR-SPIM-026) |

The firmware in `sw/` already uses word stores for these registers.

### Different implementation, same guarantee

| Block | In `ace_hz_int_signoff` | Now |
| --- | --- | --- |
| `cpu_ss`, CPU-only reset (#44) | `79da55c` and `911b7b1`. The reset request is registered and applied only at an edge where the bus is IDLE. While it is pending, ROM and RAM reads get wait states. A peripheral data phase still on the bus when the reset lands is finished by `cpu_ss` itself, with `HWDATA` held, and the CPU stays in reset until it completes. Checked with the `cpu_ss` formal harness. | `052a550` and `62d516d`: see [Reset waits for the bus](../blocks/cpu_ss/index.md#reset-waits-for-the-bus). |
| SPI master `DATA` push (#45) | `742f4f1`. A store that meets a full TX FIFO drops its remaining lanes in that cycle and sets `OVERFLOW`. A store retires with at most one lane still to push, which goes in the next cycle; a pipelined `DATA` store behind it is held for that one cycle. | `052a550`: every lane is pushed or dropped inside the store's own data phase ([`GRPR-SPIM-024`](../blocks/spi_m/spec.md#GRPR-SPIM-024)). |

In both cases a peripheral transfer is never lost or held, and firmware needs nothing special. The tests that cover the
current versions are `sw_reset_inflight` and `test_word_push_meets_full_fifo`.

## Fixed

| Issue | Block | Summary | Fix |
| --- | --- | --- | --- |
| #44 | cpu_ss | A CPU-only reset (bank switch, `ndmreset`, hart reset) cut off a peripheral transfer in its data phase. | `052a550`, `62d516d` ([`GRPR-CPUSS-011`](../blocks/cpu_ss/spec.md#GRPR-CPUSS-011)). |
| #45 | spi_m | A word store into a full TX FIFO was held, not dropped, and stalled later transfers, IDLE included. | `052a550` ([`GRPR-SPIM-024`](../blocks/spi_m/spec.md#GRPR-SPIM-024)). |
| — | uart | Byte and halfword `CTRL` writes clobbered `CLK_DIV` (`L1`); an RX overrun overwrote the oldest byte silently (`L3`). | `55fc6e9`, `8600931` ([`GRPR-UART-031`](../blocks/uart/spec.md#GRPR-UART-031)). |
| — | spi_m | Byte and halfword `CTRL`/`CMD` writes loaded every field (SPIM-ISSUE-033). | `e118fa2` ([`GRPR-SPIM-026`](../blocks/spi_m/spec.md#GRPR-SPIM-026)). |
| #53 | rom_ss | With `MEM_WORDS` not a power of two, a ROM read past the image indexed beyond the array. | An index ≥ `MEM_WORDS` returns 0 ([`GRPR-ROM-003`](../blocks/rom_ss/spec.md#GRPR-ROM-003)). |
| #38 | gpio | `GPIO_IE` reset to `0x0007` against a spec of 0. | Every GPIO register resets to 0 ([`GRPR-GPIO-018`](../blocks/gpio/spec.md#GRPR-GPIO-018)). |
| #50 | software | The committed boot ROM image did not match the layout's. | `sw/boot/` holds the image in `final/` (md5 `5c4d4f24…`, built for 8 KiB). `pnr_slim.sh` and `pnr_icg.sh` now harden the committed image instead of recompiling it (`REBUILD_ROM=1` to rebuild). |
| #52 | software | `sw/src/config.h` defined `AHB_SPI_S_BASE` for an unmapped window. | Removed; restored with the register SPI slave at `0x8000_7000`, which is now mapped. |
| #47 | PnR | `signoff_eco.sh` copied antenna and route-DRC metrics forward instead of re-measuring them. | `fb66c0c`: it resumes at `OpenROAD.CheckAntennas-1`, strips the routing obstructions, and takes route DRC from the last ECO. |
| #46 | PnR | `ROUTING_OBSTRUCTIONS` missed the VSS Metal2 strap at x 651.56–656.60 µm. | Added to `config_ace_hz.yaml`. |
| #51 | PnR | `LIB` paths hard-coded `/foss/pdks`. | `pdk_dir::` in `config_ace_hz.yaml`. |
| #49 | sign-off | Slew and cap counted against the SDC's 3 ns / 0.2 pF limits: 23 slew and 109 cap violators at max_ss. | **Waived.** Every pin meets the cell libraries' own limits at all three corners (job 10464) and timing is met; see [`WAIVER_49_slew_cap.md`](../../reports/ace_hz_hzfix_15_12_2026/WAIVER_49_slew_cap.md). |
| — | submission | The SRAM spice named in `lvs_config.json` sat in a git submodule, which the organisers' downloader cannot fetch (GitHub raw returns 404). | Copied to `hw/pd/lvs/`; `lvs_config.json` points there. |

## Open

No open issue needs an RTL change: each is handled in firmware, in the debug procedure or by how the chip is
clocked and used, and the planned re-harden keeps the RTL. Two are hardware limits that software can only avoid:
the SPI master cannot meet the PSRAM's tCEM (use the QSPI for the PSRAM), and its shift width is fixed at 8 bits
(see "Verification owed").

### UART: a TX flush can send `0x00`

Found by the UART formal proof (`hw/formal/uart/`, cover `C_TX_FLUSH_ZERO`, 19 December); the RTL is taped out.
The transmitter takes a byte from the TX FIFO when it leaves idle (`fifo_read`) and loads it into the shift
register one bit time later, at the end of the start bit. `small_sync_fifo` clears its read register on a flush.
So a `CTRL` write with `flush_tx_fifo` set in that bit time sends a `0x00` frame instead of the byte it had
fetched. A flush at any other time only drops the queued bytes, as intended.

`init_uart()` flushes both FIFOs. The boot ROM runs its own copy at reset, which is safe. A program the ROM
starts calls the driver's copy while the ROM's last reply may still be leaving: if the host sends `\n`
or `R` and then `B` before that reply has finished, the program can start with one stray `0x00` on `uart_tx`.
Hosts should wait for each reply before sending the next command (`sw/scripts/load_fw.py` does). `init_uart()`
(`sw/src/drivers/uart/uart.c`) now waits until STATUS shows `tx_empty` set and `tx_active` clear before it flushes
(`tx_empty` alone is not enough: the FIFO is already empty while the fetched byte waits for its shift load), so
programs built from 19 December are safe whatever the host does. The ROM has its own `init_uart()` and is unchanged.

The RTL is not being changed for this (the re-harden keeps it), so firmware owns the workaround:

- flush or reinitialise the UART only through the driver's `init_uart()`, never by writing `CTRL` with
  `flush_tx_fifo` directly;
- if an interrupt handler can queue TX data, disable interrupts around `init_uart()`, so no byte is queued
  between its wait and its flush;
- firmware cannot abort a frame in flight cleanly. `init_uart()` waits for the whole TX FIFO to drain, so it
  sends every queued byte rather than dropping it; nothing in the firmware needs to drop pending output.

### JTAG: `dmihardreset` can repeat the interrupted DMI access

Shown by the CDC proof's `hr_*` tasks (`hw/formal/cdc/`, cover `C_HR_DUP`, 19 December). Writing
`dtmcs.dmihardreset` resets only the DTM's `clk` side of the DMI bridge (`rst_n_dmi` in `hw/rtl/cpu_ss.sv`);
the debug module keeps its state. If an access was in flight, the `clk` side can run it a second time after the
reset, and the `jtag_tck` side can finish it with a stale response. The debug spec allows this (the access is
abandoned), and the proof shows the bridge is clean again once idle. A repeat does matter where a DMI write
has a side effect: with `sbautoincrement` a repeated `sbdata0` write also writes the next word and a repeated
read skips one; a repeated `command` write, or a `data0`/`progbuf` write with autoexec, runs the command twice.
After a `dmihardreset`, a debugger should re-read `sbcs`/`sbaddress0` and `abstractcs` before going on. A busy response is normally cleared with `dmireset`, which only clears the sticky
error and does not touch the bridge.

### JTAG: a bank switch written by the CPU leaves the debug module busy

Seen on the Arty FPGA build and reproduced on this RTL (`progbuf_bank_switch` in `fpga/sim/test_trace32_jtag.py`,
25 December). A debugger can write memory through the system bus, or by having the halted CPU run a store from the
program buffer. If it writes the bank switch register `0x7fff_fffc` the second way, the store resets the CPU in the
middle of the abstract command. The banks do switch, but `abstractcs.busy` stays set and every later register access
fails.

- Always write that register through the system bus: `SB:` in TRACE32, `riscv set_mem_access sysbus …` in OpenOCD.
  `sw/bringup/trace32/` and `sw/bringup/openocd/grouper.cfg` do. In TRACE32 a plain or `D:` address may take the
  other route while the hart is stopped; `grouper.cmm` closes it with `SYStem.MemAccessStop SB`.
- To recover, write 0 and then 1 to `dmcontrol` (`dmactive` off and on; in OpenOCD `riscv dmi_write 0x10 0`, then
  `riscv dmi_write 0x10 1`) and halt again. The test does this. A pulse on `rst_n` works too.

### Fixed in the SPI master

None other in the RTL. Fixed on 2026-12-17, all in the SPI master (`hw/rtl/spi_m/spi_m_bugs.md` has the details):

- SPIM-ISSUE-034/035/036: MOSI hold at `CLKDIV` 0, the mode-3 last edge at deselect, and CPHA=1 bits one edge
  early (found by `test_rp2040_wire_timing`, [`V-SPIM-CHK-003`](../blocks/spi_m/verification.md#V-SPIM-CHK-003)).
- SPIM-ISSUE-037/038: a transfer without a command phase sent `0x00` first (data-first: every byte one place
  late; address-first: the first address byte).
- SPIM-ISSUE-039: `UNDERRUN` set by every write of three bytes or more.
- SPIM-ISSUE-040: a `CMD`/`CTRL` store in the cycle after START rewrote the starting transfer, and `BUSY`
  read 0 in that cycle.
- SPIM-ISSUE-041: a read consumed a TX byte queued for a later write, which then hung.

Firmware on the current driver (`sw/src/drivers/spi_m/`: mode 0, `CLKDIV` 1, command-first descriptors, the
TX FIFO primed before START and exactly `len` bytes pushed, `TXN_COMPLETE` awaited before the next `CMD`)
avoids all of them on silicon. It clears `IRQ_STATUS` at the start of every call, which is also why the SoC
test never saw 039's spurious `UNDERRUN`. `final/` (`ace_hz_rh4c`) and `ace_hz_em_signoff7` include all of these fixes; the
earlier `ace_hz_hzfix_signoff` layout, used in the organisers' v8-8 integration, predates them. v8-9 uses
`ace_hz_qspi4_signoff`, which has the SPI master fixes.

### PSRAM tCEM depends on the clock

The APS6404L must not have CE# low for more than tCEM = 8 µs. The QSPI controller holds CE#[0] low for at most 68
`HCLK` cycles (proven by the `tcem` formal task, and reached by the `cover` task), which is 8 µs at 8.5 MHz.
Run the PSRAM over the QSPI between 8.5 MHz and the 10 MHz sign-off clock (the 9.8304 MHz crystal is fine); below
8.5 MHz it is outside its specification ([tCEM](../blocks/qspi/index.md#tcem-psram-timing-rules), [`GRPR-QSPI-029`](../blocks/qspi/spec.md#GRPR-QSPI-029)).

The SPI master does not meet tCEM at any clock. It is single-bit, at most 5 MHz SCK: the shortest PSRAM read or
write with data, a command, a 24-bit address and one byte, is 40 SCK (8 µs at 5 MHz), and `test_spi_m`'s 4-byte
transfers at the default 2.5 MHz are 64 SCK, 25.6 µs. Use it with the PSRAM for bring-up only, with short transfers, and
keep data that matters in the PSRAM behind the QSPI.

### Organisers' audit passes on `ace_hz_rh4c`

Run on `main` (`5a6fb9a`) on 22 December with the organisers' tools (`chipathon2026-integration` at `2f41a0a`,
`extra_be_checks` branch `wafer.space-run1` at `2714ef5`): `validate-info` reports 30 pins OK, and
`chipathon-audit --strict` reports no errors. It also checks the netlist's ports against the project DEF and that no
geometry lies outside the 1620 × 1620 µm boundary. A copy with one port renamed fails, as it should. Their tool still
generates a DEF identical, pin for pin, to the PnR template. Rerun it after any change to `final/` or `info.yaml` with
`reports/ace_hz_rh4c_21_12_2026/scripts/checks/organisers_audit.sh`; the result is in
`reports/ace_hz_rh4c_21_12_2026/organisers_check_22_12/`.

The audit is not a full-chip DRC or LVS, and it does not contain the fab's own rules. `ace_hz_em_signoff7` was not audited.

Earlier: the organisers' tools (`chipathon2026-integration`,
`agent/project-padframe-makefile` at `5f41f66`, 2026-12-15) were run on `main`'s data of that date in job 10463:
`project-def-A12/ACE` selects ACE and writes a DEF identical, pin for pin, to the PnR template (now committed as `hw/pd/integration/A12/project_defs/ACE/A12_ACE.def`);
`chipathon-audit --strict` and `validate-info` report no errors
(`reports/ace_hz_hzfix_15_12_2026/organisers_check_10463/`). Their v8-8 integration places
A12 on this template: the padring meets all 250 of its pin boxes, the twelve VDD/VSS fingers included. v8-6 had
used the earlier 181-pin template.

## Verification owed

- **GLS on `ace_hz_rh4c`** (21 December, `final/nl`; the earlier netlists' runs are in their reports):
  - Icarus, zero delay: boot 12/12 with flops powered up 0, 1 and random; JTAG 3/3; 19 of 21 firmware images
    pass, each checked to be the right image. `bus_fault` and `gpio_sync` look up RTL hierarchy and cannot run on
    a netlist; they are covered in RTL simulation only.
  - Icarus with SDF at max_ss and min_ff (flops random): 4/4 each.
  - Firmware images were run with flops starting at 0 only; random start-up is covered by the boot and JTAG runs.
  - CVC with SDF (`hw/pd/gl/cvc/run_cvc.sh`): the ROM boot greeting passes at max_ss and min_ff with no timing
    violation and only the allowlisted SDF diagnostics (one `xnor2_1`); the 20 ns-clock control fails and a
    cut-off SDF is rejected by a completeness check. It covers the ROM greeting only.
  - The vendor SRAM model (`hw/pd/gl/gf180mcu_ocd_ip_sram_1024x8m8wm1_gl_model.v`) has no setup check on
    `A[9]`, so Icarus SDF runs do not check it. CVC adds the two checks to its copy, and STA checks it from the
    Liberty.
- **[`GRPR-SPIM-011`](../blocks/spi_m/spec.md#GRPR-SPIM-011).** The spec asked for a configurable shift width; the RTL fixes it at 8 bits. Retired pending
  confirmation from the block owner.
- **[`GRPR-QSPI-023`](../blocks/qspi/spec.md#GRPR-QSPI-023).** A reduced start-up SCK was asked for; `CLKDIV` resets to 5 MHz. Retired pending confirmation.
- **Block-bench FST.** The cluster image has no `lz4.h`, so testbenches that trace FST fail to build there. Run them
  with VCD.

## Not applicable to Hazard3

Issues #37 and #39–#41 concern picorv32 and its debug unit, neither of which is in this build. See the
[archive](../archive/index.md).
