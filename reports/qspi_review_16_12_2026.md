# QSPI review: adversarial and design (2026-12-16)

Scope: `hw/rtl/qspi/ahb_qspi.sv` and `hw/rtl/qspi/qspi.sv` as on `work/qspi-tapeout`
(James's `work/qspi-merge` cherry-picked onto `main`). The formal harness written for this
review is `hw/formal/qspi/` (`ahb_qspi.sby`, `ahb_qspi_fv.sv`). "Formal" below means a
counterexample trace from its `findings` task.

## Fix status

All findings are fixed in the working tree of `work/qspi-tapeout` (not committed). The RTL
changed, so synthesis, PnR, the ECO chain, signoff, LEC and gate-level simulation all have to
be rerun before this can replace the signed-off layout.

| # | Fix | Checked by |
|---|---|---|
| F1, F2 | Owner bit. `engine_busy` (`core_busy` or a start in flight) gates every START, the CTRL write and STATUS.BUSY; the descriptor mux follows the start that issues, and `owner_mapped` keeps a window transfer's DONE/RX out of the register path. A window access behind a manual START waits in `MEM_START`. | `QSPI_MANUAL_RUNS_CMD`, `QSPI_MANUAL_DONE`, `QSPI_START_NOT_DROPPED`, `QSPI_ONE_START` (original RTL fails at steps 4 and 14); `test_manual_start_then_window_access` |
| F3 | `qspi.sv` updates SIO out/OE on the leading SCK edge and outputs the held value when CPHA = 1, so mode 3 data is launched half a period before the rising sample edge. | `QSPI_TX_STABLE_AT_SAMPLE` (original fails at step 8); `test_single_spi_read_and_mode3_quad_write` |
| F4 | tCEM policy: every PSRAM command runs at CLKDIV 0; with an address or data phase it must be QPI with at most `PSRAM_MAX_DUMMY` = 8 wait cycles. A refused START gets OKAY + CFG_ERR; a refused window access gets AHB ERROR + CFG_ERR. The SIO input path with the synchronisers bypassed is now timed, not false-pathed (below). | `QSPI_PSRAM_POLICY`, `QSPI_TCEM`; `test_psram_tcem_limits`, `test_psram_qpi_only_policy`, `test_memory_mapped_stream_respects_tcem` (now at the tapeout `STREAM_MAX_CYCLES`: CE# windows of 55 HCLK) |
| F5 | Without `FLASH_WRITE_EN`, a NOR START is allowed only for a read-only opcode set (reads, IDs, SFDP, status/config/lock reads, write disable, reset) and with no writing data phase. Erase, program, register writes and WREN are refused. | `QSPI_NOR_PROTECTED`; `test_flash_write_protection` (0x02, 0x20, 0xD8, 0xC7, 0x06, 0x01, and 0x20 disguised as a read) |
| F6 | A refused START leaves CMD unchanged. | `QSPI_REFUSED_KEEPS_CMD`; `test_flash_write_protection`, `test_psram_tcem_limits`, `test_address_error_and_invalid_spi_mode` |
| F7 | One error model: every START refusal is OKAY + a STATUS flag; AHB ERROR is kept for accesses the block cannot perform (bad register access, bad window access). | `QSPI_START_NO_ERROR` |
| F8 | Fixed with F1/F2: a CTRL write once a START is issued gets CFG_ERR. | `QSPI_CTRL_STABLE_BUSY` |
| F9 | Single-bit mode drives SIO2/SIO3 (WP#/HOLD#) high while CE# is low and releases them with it. | `QSPI_OE_LEGAL`, `QSPI_WP_HOLD_HIGH`; `test_single_bit_wp_hold_released_with_ce` |
| F10 | Found while fixing F3: the window never checked the SPI mode. CTRL and MEMCFG are checked in `MEM_START`, after any preceding register write has landed. | `QSPI_MODE_0_OR_3`; `test_window_rejects_unsupported_spi_mode` |
| Design: window dummy | New register `MEMCFG` (0x14): window target [0] and read wait cycles [15:8], reset PSRAM, 6. A manual command no longer moves the window or changes its wait cycles. | `QSPI_WINDOW_MEMCFG`; `test_window_config_independent_of_cmd`, `test_memcfg_write_then_window_access` |
| Design: INIT_DONE | Cleared when a Reset (0x99) or Exit Quad Mode (0xF5) to the PSRAM is accepted. Formal found a same-cycle race (0x35 completing as 0x99 is accepted re-set the flag), also fixed. | `QSPI_INIT_CLEARED`; `test_init_done_cleared_by_psram_reset` |
| Design: busy after window | The driver's `qspi_config()` and `qspi_command()` wait for BUSY to clear. | `sw_qspi`, `sw_qspi_mem` |

### SIO input timing (F4)

`librelane/classic/grouper_chip_core.sdc` no longer false-paths `gpio_11..14_IN`. It creates
`qspi_sck` as a divide-by-2 generated clock on the SCK pad (`gpio_8_OUT`), constrains SIO
against its falling edge (input delay 30 ns max, 2 ns min) and false-paths SIO only to
registers outside the QSPI and the GPIO synchronisers. OpenSTA on the signed-off netlist
(before these RTL fixes): SIO setup slack +41 ns (ss) / +62 ns (ff), hold +9.2 ns (ss) /
+3.86 ns (ff); whole-design WNS 0, worst hold +0.47 ns (ff). Rerun on the new layout.

### Verification

| Check | Result |
|---|---|
| `grouper_soc_lint`, `ahb_qspi_lint` | rc 0 |
| `ahb_qspi_directed` | 31/31 (was 26; the core no longer overrides `STREAM_MAX_CYCLES`; every test has a 5 ms limit) |
| `ahb_qspi_stream`, `ahb_qspi_aperture` | pass |
| `sw_qspi` | 8/8 |
| `sw_qspi_mem` | 9/9: enters QPI at CLKDIV 0, checks MEMCFG's reset value, 19 PSRAM transactions, opcodes 0x35/0xEB/0x02 only; the APS6404L model now refuses non-QPI opcodes in QPI |
| `sw_spi_m` | 9/9 |
| `sw_qspi_xip` (new) | 6/6: Hazard3 runs a routine copied into the PSRAM (loop, RAM stores, call into RAM and back, window load, 32/16-bit instructions); 109 Fast Read Quad fetches from that range, longest streamed 8 bytes |
| `sw_qspi_dbg` (new) | 7/7: JTAG System Bus Access reads/writes the window with the CPU polling it and halted; a window read at CLKDIV 1 gives sberror 2 and CFG_ERR and never reaches the PSRAM |
| `sw_psram_boot` (new) | the unmodified ROM bootloader boots `stdlib_mem` linked for the PSRAM (`build_fw.sh --link psram`): QSPI bring-up and load over the UART, jump stub in RAM; 11/11, 2886 reads from the PSRAM model after the bank switch, the first at `reset_vec` |
| `sw_qspi_bench` (new) | 4/4: the same loop, straight-line and CRC-32 routines give the same results from RAM and from the PSRAM; cycle counts in "Execution speed from the PSRAM" below |
| Formal `prove`, `generic` | pass (unbounded) |
| Formal `cover` | 11/11 reached |
| Formal `tcem` | pass (unbounded, 39 min): CE#[0] low ≤ 80 HCLK in every reachable run |
| Formal `live` | LIVE_RESULT |

Mutation checks: each mutant undoes one fix.

| Mutant | Change | Formal | Block suite (31 tests) |
|---|---|---|---|
| `F5_erase_allowed` | NOR opcode allowlist removed (erase/WREN pass without `FLASH_WRITE_EN`) | `QSPI_NOR_PROTECTED`, step 4 | `test_flash_write_protection` |
| `F6_cmd_written` | CMD fields written on a refused START | `QSPI_REFUSED_KEEPS_CMD`, step 4 | `test_flash_write_protection` and 2 more |
| `F7_blocked_error` | blocked NOR START answered with AHB ERROR again | `QSPI_START_NO_ERROR`, step 3 | `test_flash_write_protection` |
| `F9_no_wp_hold` | WP#/HOLD# not driven in single-bit mode | `QSPI_OE_LEGAL`, step 5 | 5 tests, incl. `test_single_bit_wp_hold_released_with_ce` |
| `F4_clkdiv_unchecked` | PSRAM START at CLKDIV ≠ 0 accepted | `QSPI_PSRAM_POLICY`, step 6 | `test_psram_tcem_limits` |
| `F4_dummy_unchecked` | PSRAM START with > 8 wait cycles accepted | `QSPI_PSRAM_POLICY`, step 6 | `test_psram_tcem_limits` |
| `F4_single_bit_psram` | single-bit PSRAM START with address/data accepted | `QSPI_PSRAM_POLICY`, step 21 | `test_psram_qpi_only_policy` |
| `F4_window_unchecked` | window ignores the PSRAM mode/CLKDIV/dummy rules | `QSPI_PSRAM_POLICY`, step 6 | `test_psram_qpi_only_policy`, `test_psram_tcem_limits` |
| `F10_window_mode` | window ignores CPOL ≠ CPHA | `QSPI_MODE_0_OR_3`, step 6 | `test_window_rejects_unsupported_spi_mode` |
| `MEMCFG_dummy_from_cmd` | window wait cycles from `CMD.DUMMY` | `QSPI_WINDOW_MEMCFG`, step 5 | 11 window tests |
| `MEMCFG_target_from_cmd` | window target from `CMD.TARGET` | `QSPI_WINDOW_MEMCFG`, step 5 | 5 window tests |
| `INIT_not_cleared` | 0x99/0xF5 do not clear `INIT_DONE` | `QSPI_INIT_CLEARED`, step 26 | `test_init_done_cleared_by_psram_reset` |
| `INIT_same_cycle` | 0x35 completing in the cycle a 0x99 is accepted re-sets `INIT_DONE` | `QSPI_INIT_CLEARED`, step 25 | not caught (one-cycle race; formal only) |
| `WINDOW_nor_write` | window write to the NOR allowed | `QSPI_NOR_PROTECTED`, step 5 | `test_memory_mapped_nor_read_and_write_rejection` |
| `STREAM_unlimited` | `STREAM_MAX_CYCLES` 255 (no tCEM cut) | `QSPI_TCEM`, step 87 (depth 130) | `test_memory_mapped_stream_respects_tcem` |

The round-1 mutants (the original RTL against the F1/F2 and F3 properties) fail at steps 4, 14 and 8.

Not covered: a NOR model (NOR reads are checked at the wire only); the SPI master's MISO
(gpio 7) has the same synchroniser-bypass question as SIO and is not addressed here.

## Adversarial findings

The findings and design review below describe the RTL as reviewed, before the fixes above.

| # | Severity | Finding | Evidence |
|---|---|---|---|
| F1 | **High** | A manual START is silently replaced by a window transaction | Formal, 4 cycles |
| F2 | **High** | A manual transaction's DONE / RX_VALID / DATA is lost if a window access arrives before it ends | Formal, 13 cycles |
| F3 | Medium | Mode 3 (CPOL=1, CPHA=1) changes TX data on the edge the device samples | Formal, 8 cycles |
| F4 | Medium | tCEM (8 us CE# low) is only met in QPI at CLKDIV 0; single-bit transfers always exceed it | Arithmetic; `tcem` task |
| F5 | Medium | `FLASH_WRITE_EN` does not block NOR erase commands | Reading `ahb_qspi.sv:342` |
| F6 | Low | A CMD write that gets an AHB ERROR (blocked NOR write) still updates CMD | Reading `ahb_qspi.sv:417`, `:682` |
| F7 | Low | START rejections are reported inconsistently: blocked NOR write → ERROR; bad mode, bad address, busy → OKAY plus STATUS bit | Reading `ahb_qspi.sv:338-348` |
| F8 | Low | A CTRL write in the cycle after START is accepted even though the transfer is already starting | Formal (`prove`, first run) |
| F9 | Low | In single-bit mode, SIO2/SIO3 (WP#/HOLD# on a NOR) are not driven | Reading `qspi.sv:156` |

### F1: manual START replaced by a window transaction

`ahb_qspi.sv` muxes the engine's descriptor on `mem_active` (lines 247-256), and the manual
start pulse `manual_core_start` is registered one cycle after the CMD write's data phase.

1. Cycle 0: the CMD write (START = 1) is in its data phase. The next address phase on the bus
   is a window access, so `mem_request` is high and `mem_state` moves to `MEM_START`.
2. Cycle 1: `manual_core_start` reaches the engine. The engine is idle, so it latches the
   descriptor; but `mem_active` is already 1, so it latches the window opcode, address and
   `stream_enable = 1`. `MEM_START` sees `core_busy == 0` and also raises `mapped_core_start`.
3. Cycle 2: the engine is busy, so `mapped_core_start` is ignored. The window transfer runs on
   the manual start pulse and completes normally.

The manual command never runs, and nothing reports it. This is a store to CMD followed
immediately by any PSRAM load or store, which Hazard3 issues back to back. Firmware that
polls DONE after that sequence hangs: see F2.

### F2: manual completion lost

`status_done`, `status_rx_valid` and `data_reg` are only updated `if (core_done && !mem_active)`
(lines 458, 468): completion is credited by whoever is active when the transaction ends, not
by whoever started it. A window access that arrives while a manual transaction is still running
(in the trace, during its final CE#-high phase) moves `mem_state` to `MEM_START` to wait. The
manual transaction then ends with `mem_active == 1`, so:

- STATUS.DONE is never set, and neither is the DONE interrupt;
- for a read, RX_VALID is never set and DATA keeps its old value;
- for the PSRAM QPI-entry command (0x35), `status_init_done` is never set.

**Fix for F1 and F2:** latch an owner bit in the engine at START (manual or mapped) and use it,
not `mem_active`, for the descriptor mux, `stream_enable`, and the DONE/RX crediting. Make
`MEM_START` wait for `!core_busy && !manual_core_start`. The `findings` task covers both; with
the fix it should pass and move into `prove`.

### F3: mode 3 TX timing

Modes 0 and 3 both have the device sample on the rising SCK edge. `qspi.sv` shifts TX data
(lines 306-307) in the trailing-edge branch. In mode 0 that is the falling edge, which is
correct. In mode 3 it is the rising edge: data changes in the same HCLK edge that raises SCK,
so the device sees zero hold time. RX sampling in mode 3 (on the trailing, rising edge) is correct.
Firmware uses mode 0, so either fix the TX edge for CPHA=1 or reject mode 3 the way modes 1
and 2 are rejected.

### F4: tCEM

The APS6404L holds CE# low for at most tCEM = 8 us so that it can refresh; that is 80 HCLK at
10 MHz. `STREAM_MAX_CYCLES = 48` is fixed and assumes QPI at CLKDIV 0:

| Configuration | One 32-bit window read, CE# low | vs 8 us |
|---|---|---|
| QPI, CLKDIV 0, 6 dummy | 22 SCK = 44 HCLK; with one streamed word about 66 HCLK | inside (the `tcem` task checks the bound) |
| SPI, CLKDIV 0 | 64 SCK = 128 HCLK = 12.8 us | 1.6x over |
| SPI, CLKDIV 1 (what `test_qspi_mem.c` uses) | 64 SCK x 400 ns = 25.6 us | 3.2x over |

Single-bit mode can never meet tCEM on a full read; even one byte is 40 SCK = 8.0 us at
CLKDIV 0. The QPI CLKDIV 0 case in turn needs the SIO input synchronisers bypassed (data
otherwise arrives a bit late, which is why the firmware bypasses SIO1). That bypassed path is a false path
in the SDC, so its timing is never checked. The only tCEM-compliant configuration therefore depends on an
unverified timing path. The PSRAM model does not check tCEM (noted in
`docs/archive/picorv32-system/09-physical-design.md`).

### F5: NOR protection is partial

`start_blocked_flash` (line 342) blocks only NOR commands with a write data phase. Sector,
block and chip erase (0x20, 0xD8, 0xC7) have no data phase, so they pass with
`FLASH_WRITE_EN = 0`. A NOR still needs WREN (0x06) first, but a firmware bug that issues
WREN then an erase is not stopped. If FLASH_WRITE_EN is meant as a safety interlock, gate it on
the opcode, or on every NOR command except a known read set.

### F6-F9

- **F6.** For a NOR data-write START with `FLASH_WRITE_EN = 0`, the transfer is answered with
  ERROR, but the `REG_CMD` arm still writes the CMD fields, because only `start_busy_error`
  suppresses them. A bus error should normally leave registers unchanged.
- **F7.** Of the four START rejections, only the blocked NOR write raises an AHB ERROR; bad
  mode, bad PSRAM address and START-while-busy return OKAY and set a STATUS bit. Pick one
  model, or document the split.
- **F8.** `core_busy` rises the cycle after `manual_core_start`, so a CTRL write in the cycle
  right after START is accepted with no CFG_ERR. The running transfer keeps the settings it
  latched, so it is harmless to that transfer, but "CTRL writes while busy are ignored" is not
  quite true. Its only visible symptom is that idle SCK moves to the new CPOL once the transfer
  ends; `QSPI_SCK_QUIET` allows exactly that.
- **F9.** In single-bit mode only SIO0 is driven. On a NOR, SIO2/SIO3 are WP# and HOLD#. Every
  GPIO register resets to 0, including the pull-ups, so they float unless firmware enables
  the pull-ups or the board has them. A floating HOLD# can pause the NOR.

## Design review

**Architecture.** One serial engine is shared by a register-driven command path and a memory
window, with the window muxed in by `mem_active`. Sharing is fine, but the engine has no notion
of who owns the transfer in flight. F1 and F2 both come from that, and an owner bit fixes both.

**Configuration coupling.**

- `CTRL.QUAD_MODE` is global, so the PSRAM and NOR must be in the same mode. A NOR is normally
  single-bit or 1-4-4; this engine's quad is 4-4-4, so a NOR has to be put into QPI first.
- Window reads in QPI take their dummy count from `CMD.DUMMY`. Any manual command that changes
  DUMMY silently breaks window reads until it is restored. A separate window-dummy field would
  remove that trap.
- The tCEM limit (`STREAM_MAX_CYCLES`) is a parameter fixed for CLKDIV 0 at 10 MHz; it does not
  scale with CLKDIV (F4).

**Bus behaviour.**

- A window access stalls the bus for the whole transfer: about 44 HCLK for a QPI read, and
  hundreds in single-bit mode. Interrupt latency for code running from PSRAM inherits that.
- Streaming needs the next window access in the very cycle the previous one completes, which
  AHB pipelining makes natural for straight-line code fetch; any data access, or a gap of one
  cycle, ends the stream.
- After a window access the engine is still finishing (FINISH, CS_HIGH), so a CTRL or START
  write right after it is rejected with CFG_ERR. Firmware has to poll BUSY first. That should be
  in the driver and the block doc.

**Error model.** Window errors (misaligned, NOR write, NOR address bit 22) are AHB ERRORs, the
same as invalid register accesses. Register-side START errors are mixed (F7).

**Status.** `STATUS.INIT_DONE` only records that a 0x35 was sent in single-bit mode. It never
clears (for example after a PSRAM reset back to SPI), and nothing in the hardware depends on it.
It is informational at best.

**Clocking.** SCK is HCLK / (2 x (CLKDIV + 1)): at most 5 MHz at 10 MHz HCLK. The CE# setup and
hold and the CS-high time are each one SCK half period or longer, which meets the APS6404L
minimums at any CLKDIV. Reads at CLKDIV below about 2 need the input synchronisers bypassed
(see F4).

**What the formal harness proves** (`prove`, unbounded PDR, Hazard3-style manager):

- the AHB-Lite subordinate rules on registers and window together;
- one chip select at a time, and no SIO driven while deselected or in the dummy and read phases;
- SIO enables are 0000, 0001 or 1111 and match the latched mode;
- SCK holds still while deselected and sits at CPOL whenever CE# moves;
- a continued (streamed) transfer is always the next address, in the same direction.

`generic`, `tcem`, `live` and `cover` results: see the end of this file.

**Not covered by the harness:** the serialised and deserialised data values (the window's data
integrity is left to simulation: `test_qspi_stream.py`, `qspi_mem`), the register reset
values and read-back, and the IRQ.

## Adversarial review, round 3 (17 Dec 2026)

Of the RTL as it would tape out (the round-2 fixes included), its decode in `interconnect_ss`, the SIO constraints,
the driver, `psram.ld`, the PSRAM bring-up and `load_fw.py`. No RTL defect found. Four findings outside it, all fixed:

| # | Severity | Finding | Fix | Check |
|---|---|---|---|---|
| R3-1 | Medium | CE#1 (pad 10) left floating: only `test_qspi.c` routed it to the QSPI; the ROM bring-up (`psram_bringup()`, `load_fw.py --psram`) and the `qspi_mem`/`xip`/`dbg`/`bench` tests did not. A NOR on the board could be selected and drive SIO during PSRAM reads. Both selects also float from reset. | Pad 10 is routed in every bring-up; board pull-ups on pads 9 and 10 are documented (block page, bring-up guide). | `sw_qspi_*`, `sw_psram_boot` |
| R3-2 | Low-Medium | Bring-up assumed the PSRAM was in SPI mode. After a reset that keeps it powered it is in QPI, and the single-bit `0x35` arrives as `0xCC`/`0xCE`/`0xEC`/`0xEE`, ignored only because none is a command; `INIT_DONE` set regardless. | Exit Quad Mode (`0xF5`) is sent in QPI first: `qspi_psram_enter_qpi()` in the driver, `psram_bringup()` for the bootloader. | `sw_qspi_xip` starts the PSRAM model in QPI and requires `0xF5` then `0x35` |
| R3-3 | Low | The bring-up guide said "QSPI flash on `gpio_8`–`gpio_14`"; `CE_N[0]` is the PSRAM, `CE_N[1]` an optional NOR, in this and the signed-off build. | Guide corrected (`work/lec-check`, local commit `19dd647`). | – |
| R3-4 | Low | `run_target.py` scored a cocotb leg from `results.xml` in a work root shared with other legs, so a firmware build failure passed on the previous leg's results (GitHub jobs are fresh checkouts; local runs were affected). | Stale `results.xml` and `coverage.dat` are removed before each run. | A leg with a missing firmware now reports 0/1, exit 1 |

Checked and found sound: the window FSM against concurrent manual commands, stream continuation rules, the two-cycle
error response, NOR write protection, page crossing (Linear Burst crosses the 1 KiB page), the window decode, the SCK
generated clock and SIO capture window, the loader's verify path, and the JTAG DTM reset (asynchronous on silicon).


`sw/tests/test_qspi_bench.c` (CI leg `sw_qspi_bench`) copies the same position-independent
routines to RAM and to the PSRAM and times them with `mcycle`. Cycles, top-level RTL simulation,
10 MHz, CLKDIV 0, QPI, 6 wait cycles:

| Routine | RAM | PSRAM | Ratio |
|---|---|---|---|
| Loop: 6 instructions, 32 passes, data in RAM | 268 | 8,755 | 33x |
| 64 straight-line 32-bit instructions | 71 | 2,376 | 33x |
| Bitwise CRC-32 of 128 bytes (compiled C, 21 instructions) | 2,255 | 61,159 | 27x |

Counts move by a few cycles between builds as the image layout changes. That is about 37
cycles per instruction fetched from the PSRAM. Three speed-ups were built
behind parameters, measured, and then removed (17 Dec 2026). The 8 KiB SRAM holds all current
firmware and runs it at full speed. The PSRAM is used for data and as an option for code, so
the gain did not justify the risk and area this close to tapeout. For the record:

| Variant (earlier build of the benchmark) | Loop | Straight | CRC | `ahb_qspi` area (um2) | Flops | Chip utilisation |
|---|---|---|---|---|---|---|
| As built | 8,754 | 2,378 | 61,157 | 70.0k | 438 | 85.9% |
| Stream limit from the tCEM budget, not a fixed 48 cycles | 8,754 | 2,378 | 61,157 | 69.9k | 439 | no change |
| SCK = HCLK (clock-gated SCK, negedge TX) | 3,810 | 1,008 | 29,261 | 73.0k | 449 | +0.1 pt |
| 64-byte read cache in the window (SCK/2) | 658 | 2,378 | 2,775 | 143.1k | 1,068 | +2.9 pt |
| All three | 426 | 1,008 | 2,503 | 145.5k | 1,078 | +3.0 pt |
| All three, 128-byte cache | not run | | | 212.8k | 1,666 | +5.7 pt |

Area is yosys block synthesis to the slow-corner GF180 library. The utilisation column is the
change on the 2.52 mm2 core of the `ace_hz_qspi` run. All variants met 10 MHz internally.

What each one would need if a later chip takes it up:

- **Stream budget.** It gains nothing alone: at SCK = HCLK/2 the 80-cycle tCEM budget still
  fits only two words per transaction. With SCK = HCLK it saves 6-14%.
- **SCK = HCLK.** About 2x everywhere for about 3k um2. The read-data window shrinks from
  100 ns to 50 ns: scaled from the last SIO signoff (+41 ns at the slow corner with 30 ns
  outside the chip), that is about -9 ns. It needs a board-level delay under about 20 ns, or
  sampling half a cycle later, and chip-level STA with a divide-by-1 generated clock on the
  SCK pad.
- **Cache.** 22x on loops, nothing on straight-line code (no prefetch). It doubles the block,
  and its 630 extra flops clock every cycle (about 2x the block's power).

## Next steps

1. Freeze the RTL, then rerun synthesis, PnR, the ECO chain, signoff (DRC, LVS, three-corner STA
   with the new SIO constraints), LEC and gate-level simulation on the new netlist.
2. Decide whether the SPI master's MISO path needs the same treatment as SIO.
