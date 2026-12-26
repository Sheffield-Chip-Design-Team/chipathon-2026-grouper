# Formal verification (Hazard3 SoC, branch `hz/ace-8k`)

SymbiYosys checks for the SoC as `hz/ace-8k` builds it: Hazard3's own
riscv-formal setup for the CPU core, and an open-source AHB-Lite protocol
checker plus reference models for the CPU subsystem (`cpu_ss`), the
peripheral subsystem (`periph_ss`), the fabric and the GPIO controller.

```bash
source ~/Documents/EDAs/env.sh     # sby, yosys with read_slang, bitwuzla
make formal                        # every check; all must pass
make formal-all                    # also the tasks that track open findings (none now)
make formal-isa                    # riscv-formal on Hazard3 (long; JOBS=N)
make formal-ci                     # what CI runs: hready_cone.sh + every task under ~5 min
make formal-deep                   # deeper bounded runs: cpu_ss deep (bmc 40), QSPI live_bmc (160) and data_bmc (80); hours
                                   # 2026-12-17: all pass, 766 s / 1184 s / 1399 s on an M-series Mac
sby -f hw/formal/gpio/ahb_gpio_ctrl.sby soc     # one task, from its directory
```

On the cluster, `hw/formal/formal_job.sh` runs the same tasks in parallel as
an SGE job (`TASKS`, `JOBS`, `TIMEOUT`; see the script's header).

Counterexamples land in `hw/formal/<block>/<sby>_<task>/engine_0/*.vcd`.

Every harness reads the RTL with `read_slang`. slang ignores `$anyseq` and
`(* anyconst *)`, so free inputs are left undriven and the scripts run
`setundef -undriven -anyseq` after `flatten`; values that must hold for a
whole trace are top-level inputs with an `assume` that they never change.
Assertion labels inside loops must come from `generate` blocks: slang
crashes on duplicate labels in a procedural `for`.

## Where the checker comes from

`ahb_lite_pc/ahb_lite_pc.sv` follows Arm's AHB-Lite protocol checker as
documented in the Cortex-M System Design Kit TRM, **ARM DDI 0479B section 7.2**
(Non-Confidential): same ports (`HSELx`, `HREADY`/`HREADYOUT`, `HCLKEN`, …),
same parameters (`AHBLitePC_Master`, `AHBLitePC_Interconnect`) and the same
six rule groups, each `0` check / `1` assume / `2` ignore:

| Group | Side | Meaning |
|---|---|---|
| `ERRM` | manager | protocol errors in manager-driven signals |
| `RECM` | manager | protocol recommendations |
| `AUXM` | manager | X checks (simulation only) |
| `ERRS` | subordinate | protocol errors in subordinate-driven signals |
| `RECS` | subordinate | recommendations |
| `AUXS` | subordinate | X checks (simulation only) |

Arm's checker source (`AhbLitePC.v`) is licensed with the CMSDK and is not
public, so none of it is used. Every rule is written from the public
**AMBA AHB Protocol Specification, ARM IHI 0033C** (Non-Confidential). Rule
names follow Arm's prefix convention but are our own.

For formal, per DDI 0479B table 7-6: when the DUT is a subordinate, set
`ERRM=1` (assume a legal manager) and `ERRS=0` (prove the DUT); when the DUT
is a manager, the reverse.

### Rules

| Rule | IHI 0033C | Requirement |
|---|---|---|
| `ERRM_HTRANS_RESET` | 7.1.2 | HTRANS is IDLE during reset |
| `ERRM_HSIZE_WIDTH` | 3.4 | HSIZE no wider than the data bus |
| `ERRM_HADDR_ALIGN` | 3.6 | NONSEQ/SEQ addresses aligned to HSIZE |
| `ERRM_SINGLE_NONSEQ` | 3.2 | a SINGLE burst uses NONSEQ only |
| `ERRM_SEQ_IN_BURST` | 3.2 | SEQ/BUSY only inside a burst |
| `ERRM_BURST_CTRL` | 3.2, 3.4, 3.8 | control constant through a burst |
| `ERRM_BURST_ADDR` | 3.2, 3.6 | SEQ/BUSY address = next beat (incrementing or wrapping) |
| `ERRM_BURST_1KB` | 4.2 | incrementing bursts do not cross 1KB |
| `ERRM_BURST_LENGTH` | 3.6.2 | fixed-length bursts run to length unless an ERROR occurred (`AHBLitePC_Interconnect=0` only: a multi-layer interconnect may terminate bursts) |
| `ERRM_ERROR_CANCEL` | 3.6.2, 3.7.2 | during a two-cycle ERROR the waiting address phase is either cancelled (HTRANS to IDLE) or left unchanged |
| `ERRM_HTRANS_WAIT` | 3.7.1 | only IDLE→NONSEQ, BUSY→SEQ (fixed), BUSY→any (INCR) during waits |
| `ERRM_HADDR_WAIT` | 3.7.2 | address held during waits (not IDLE, not after ERROR) |
| `ERRM_CTRL_WAIT` | 3.7.2, 3.4, 3.8 | control held during waits |
| `ERRM_HWDATA_WAIT` | 6.1.1 | write data held on the used lanes until HREADY |
| `ERRM_HREADY_ROUTE` | 4.3 | a subordinate sees its own HREADYOUT on HREADY while it owns the data phase (`AHBLitePC_Interconnect=0` only) |
| `RECM_IDLE_ALIGN` | 3.6 | IDLE addresses aligned |
| `RECM_LOCK_END_IDLE` | 3.2 | a locked sequence ends with an IDLE (HMASTLOCK falls only after a locked IDLE) |
| `ERRS_HREADYOUT_RESET` | 7.1.2 | HREADYOUT high during reset |
| `ERRS_IDLE_OKAY` | 3.2, 4.2.1 | IDLE/BUSY get a zero-wait OKAY |
| `ERRS_ERROR_2ND_CYCLE` | 5.1.3 | ERROR first cycle is followed by the second |
| `ERRS_ERROR_1ST_CYCLE` | 5.1.3 | ERROR is always two cycles (no one-cycle ERROR) |
| `RECS_MAX_WAIT` | 5.1.2 | wait states bounded by `MAX_WAIT_STATES` |
| `AUXM_X_*`, `AUXS_X_*` | 8.2 | signal validity (no X), simulation only |

Two deliberate choices on subordinate ports, where only the subordinate's own
`HRESP` is visible: the wait-state hold rules apply only while that port owns
the data phase (another subordinate may be mid-ERROR, when the manager may
change its address phase), and bursts are tracked only if they start there
(a burst never crosses a decode boundary, 4.2).

Not rules, deliberately: what a subordinate drives on HRESP/HREADYOUT while
it does not own the data phase (the specification leaves it undefined and the
interconnect ignores it), and the locked-transfer sequence beyond the IDLE
recommendation (no locking manager in this SoC).

## Proofs

| Task | Mode | What it proves | Status |
|---|---|---|---|
| `gpio … soc` | prove | `ahb_gpio_ctrl` (20 pads) with `cpu_ss`'s manager behaviour (IDLE/NONSEQ, SINGLE): every ERRS/RECS rule, zero-wait accesses, ERROR exactly on writes to `GPIO_IN`/reserved offsets, read data, and every register against an independent model with every reset value 0 | **pass** (unbounded) |
| `gpio … generic` | prove | `soc` against any legal AHB-Lite manager, BUSY included | **pass** (unbounded): #33 fixed |
| `interconnect … ship` / `debug` | prove | 5-slot fabric (6 with `DEBUG_PERIPH`): decode against the firmware map, one-hot select, fan-out, response/read-data routing, HREADY routing, the default subordinate's two-cycle ERROR on unmapped addresses (the SPI-slave window included), CPU-side ERRS | **pass** (unbounded): #32 fixed |
| `interconnect … ship_mapped` / `debug_mapped` | prove | the same with unmapped addresses assumed away | **pass** (unbounded) |
| `interconnect … ports_bmc` | bmc 20 | `ship_mapped` plus every ERRM rule on every peripheral port | **pass** |
| `cpu … no_reset` | bmc 20 | `cpu_ss` with Hazard3, the DM and the DTM replaced by free stubs (`hazard3_stubs.sv`), real `hazard3_reset_sync`, ROM/RAM modelled one tracked word at a time: the CPU-side bus is a legal AHB-Lite subordinate (ERRS); the peripheral port is a legal manager (ERRM); the bank register changes only on a write of `0x7fff_fffc`; RAM never sees a read and a write in one cycle; a RAM byte holds its last write and reads return it, through the collide wait state; ROM and bank-switch reads return their own data; peripheral HREADY/HRESP/HRDATA reach the CPU only for its own peripheral data phase; local accesses get zero-wait OKAY; HTRANS reaches the peripherals only for peripheral addresses. CPU resets other than the system one are assumed away | **pass** |
| `cpu … no_dm_reset` | bmc 20 | `no_reset` with the bank-switch CPU reset allowed | **pass**: H-1 fixed |
| `cpu … full` | bmc 20 | `no_dm_reset` with the debug module's hart and system resets free | **pass**: H-1 fixed |
| `cpu … cover` | cover 24 | a RAM read colliding with a write, a ROM read, a bank switch, a peripheral wait state, a peripheral ERROR, a bank-register read; and each CPU reset source (bank switch, `ndmreset`, hart reset) arriving during a peripheral wait state, the first ERROR cycle, a RAM read replay and an idle bus, then being applied | **pass** (steps 5-9) |
| `soc … soc_waived` | bmc 80 | `periph_ss` (the real UART, GPIO/`io_ss`, QSPI, SPI master and fabric; external port tied off as at the top level) under `cpu_ss`'s manager behaviour: ERRS and `RECS_MAX_WAIT` (16) on the CPU port and ERRS on every peripheral port, with the SPI-master TX-overflow case assumed away (the old H-2 waiver) | **pass** (40 clocks) |
| `soc … soc` | bmc 40 | `soc_waived` without that assumption | **pass**: H-2 fixed |
| `soc … bmc` | bmc 40 | `soc` against any legal manager | **pass**: H-2 fixed |
| `soc … cover` | cover 40 | a peripheral wait state, an ERROR, a read | **pass** |

`periph_ss` runs with `multiclock on`: the SPI master and QSPI generate their
own clocks, so the harness has a real `$global_clock` (`soc/fv_clk.v`, read
with `read_verilog -formal`) and every input changes only on the falling
edge.

All checks are bounded except the GPIO and fabric proofs. `cpu … no_reset`
does not close by induction (the CTI ends on `ERRM_HWDATA_WAIT` from an
unreachable data-phase state); it needs invariants tying the reference model
to `dph_*` before it can be a proof.

### Mutation checks (2026-12-14)

Each mutant is one deliberate RTL bug in a scratch copy; the check must fail.

| Mutant | Caught by |
|---|---|
| GPIO `access` keyed on `HTRANS != IDLE` again (BUSY as a transfer) | `gpio … generic`, `INV_READ_EN` |
| GPIO `access` ignores `HTRANS` (IDLE as a transfer), inside `periph_ss` | `soc … soc_waived`, `ERRS_IDLE_OKAY` on the CPU and GPIO ports, step 5 |
| `cpu_ss` RAM `collide = 0` (read and write in one cycle) | `RAM_SINGLE_PORT` |
| `cpu_ss` bank switch on any write to `0x6000_0000`-`0x7fff_ffff` | `BANK_REG`, step 6 |
| `cpu_ss` peripheral `HTRANS` not gated by `sel_ext` | `EXT_ONLY`, step 4 |

## QSPI: `qspi/ahb_qspi.sby`

`ahb_qspi_fv.sv` wraps `ahb_qspi` (registers and memory window) and `qspi.sv`
under the AHB-Lite checker, with the registers and the window as two
subordinate ports of one manager. Read data and SIO inputs are free.

| Task | Mode | What it proves | Status (16 Dec 2026) |
|---|---|---|---|
| `prove` | prove (`abc pdr`) | Hazard3-style manager. Bus: one CE# at a time; no SIO driven while deselected or in dummy/read phases; OE only 0000, 1100, 1101, 1111 and matching the mode; WP#/HOLD# high through single-bit transfers. SCK quiet while deselected and at CPOL when CE# moves; modes 0 and 3 only; TX stable at the sample edge. PSRAM policy (CLKDIV 0, QPI for address/data, ≤ 8 wait cycles); NOR protection (read-only opcode set unless `FLASH_WRITE_EN`, no window writes). Register path: a START is never dropped or doubled, a manual START runs its own descriptor and gets its own DONE (owner bit), a refused START gets OKAY and leaves CMD unchanged, CTRL stable while busy, `INIT_DONE` cleared by 0x99/0xF5. Window: streams are sequential, target and wait cycles come from `MEMCFG` | **pass** (unbounded) |
| `generic` | prove | `prove` against any legal AHB-Lite manager (BUSY, bursts) | **pass** (unbounded) |
| `tcem` | prove | `prove` plus CE#[0] low for at most 80 cycles (tCEM at 10 MHz) | **pass** (unbounded, 39 min) |
| `live` | prove | `prove` at CLKDIV 0 with `CMD.DUMMY` and `MEMCFG.DUMMY` ≤ 8 assumed: no transfer waits more than 400 cycles (`RECS_MAX_WAIT`) | **open**: PDR did not converge; no counterexample within 126 cycles (7 h, 2026-12-17) |
| `data` | prove | window data integrity against a device-side decoder of the serial bus: opcode, address, every data byte and its lane, completeness | **open**: PDR did not converge; no counterexample within 46 cycles (7 h, 2026-12-17) |
| `datacover` | cover | reachability for `data` | **pass** |
| `cover` | cover 160 | a stream, a quad read, a window error, INIT_DONE, a mode 3 write, a single-bit NOR read, a blocked NOR command, a NOR window read, INIT_DONE cleared, a long single-bit NOR transfer, a PSRAM transfer of ≥ 60 cycles | **pass** (11/11) |

### QSPI mutation checks (16 Dec 2026)

Each mutant is one fix from `reports/qspi_review_16_12_2026.md` undone, checked
with a bounded run (`smtbmc`, depth 60, TCEM properties on).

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

## SPI master: `spi_m/ahb_spi_m.sby`

`ahb_spi_m_fv.sv` checks the block's AHB face after the HREADYOUT fix
(`bfa680e`: a CTRL write whose data is illegal is answered with a registered
wait state, not a combinational HWDATA→HREADYOUT path). Multiclock, with the
inputs held while HCLK is low; `ahb_lite_pc` with `MAX_WAIT_STATES` 4.

Two assumptions are the harness's own, because `ahb_lite_pc` does not supply
them in multiclock: write data holds through wait states **on the active byte
lanes only** (an all-lane hold hid a counterexample), and `HREADYIN` follows
`HREADYOUT` during this slave's data phase.

| Task | Mode | Checks | Result |
|---|---|---|---|
| `soc` | prove, depth 16 | CTRL against a reference model (`SPIM_CTRL_MODEL`); an illegal CTRL write waits exactly one cycle then errors in two (`L0_WAIT`, `L0_ERR2`); a legal one never waits (`NO_L0_ZERO_WAIT`); bounded waits (`L0_BOUND`); `CTRL_READ`; no HWDATA term in HREADYOUT/HRESP (`NO_WDATA_PATH`) | **pass** (unbounded) |
| `generic` | prove, depth 16 | as `soc`, any legal AHB-Lite manager | **pass** (unbounded) |
| `cover` | cover 70 | back-to-back CTRL writes, an address phase in an ERROR's second cycle, an illegal pair, a write refused while busy; a whole byte on the wire in mode 0 and in mode 3 (`SPIM_COVER_BYTE_MODE0/3`, reached at step 47); a late first data byte (`SPIM_COVER_LATE_LOAD`) | **pass** (7/7) |

The wire layer (added 17 Dec 2026 with the SPIM-ISSUE-034/035/036 fix) is part
of `soc` and `generic`: MOSI changes only while SCK is low, so never on a
rising (sampling) edge (`SPIM_WIRE_MOSI_SCK_LOW`; it was "only on a falling
edge" until SPIM-ISSUE-037, whose late first byte appears while SCK rests low); SCK moves only while
selected, apart from following a CPOL write while idle
(`SPIM_WIRE_SCK_SELECTED`); SCK rests at CPOL while deselected
(`SPIM_WIRE_SCK_IDLE`); `CS_N` stays low for at least one `HCLK` after the last
rising edge (`SPIM_WIRE_CS_HOLD`). From START until the core is idle the descriptor, CPOL and
`CLKDIV` do not change (`SPIM_DESC_STABLE`, SPIM-ISSUE-040; the old logic fails
it at step 11). `SPIM_INV_MODE` (`CPOL == CPHA`) and `SPIM_INV_LOAD_PENDING`
(a pending late load only in a write data phase, SCK at rest) close the
induction. The pre-fix RTL fails `SPIM_WIRE_CS_HOLD` and
`SPIM_WIRE_SCK_SELECTED`; half-period setup and hold are measured by the
block tests, not here.

Mutants (2026-12-17), one RTL change each:

| Mutant | Caught by |
|---|---|
| combinational legality check (the pre-`bfa680e` path) | `L0_WAIT`, `NO_WDATA_PATH` |
| pipelined address phase not held through the wait | `L0_RESP` |
| CTRL committed in the first cycle | `SPIM_CTRL_MODEL` |
| wait state sticky | `L0_WAIT` |
| busy check removed | `SPIM_CTRL_MODEL`, step 13 (why the depth is 16, not 12) |
| legality checked every cycle | not caught: equivalent under the lane-hold rule |
| stall on any lane, not just lane 0 | `NO_L0_ZERO_WAIT` |

## UART: `uart/ahb_uart.sby`

`ahb_uart` with the whole core below it (FIFOs, divider, TX/RX, synchroniser); `uart_rx` free.

- AHB-Lite subordinate rules (ERRS/RECS of `ahb_lite_pc`) proven, `soc` and `generic` managers.
- Writes to STATUS or RXDATA, a write to a full TX FIFO and a read of an empty RX FIFO get a two-cycle ERROR;
  every other access is zero-wait OKAY.
- CTRL holds what was written, per byte lane, from the reset values; an OKAY read of CTRL returns it.
- The FIFOs, against an independent model in the harness (a four-entry queue per direction, driven only by
  bus transfers, the transmitter's fetch strobe and the receiver's frame-done strobe):
  - "TX full", "RX empty" and the other status flags match the model; the ERROR rules use the model, not
    the DUT's flags;
  - the byte the transmitter loads into its shift register is the one the model popped;
  - an OKAY read of RXDATA returns the model's oldest byte (0 after a flush);
  - an RX overrun is flagged exactly when a frame completes into a full RX FIFO.
- Found: a TX flush in the bit time between the transmitter's fetch and its shift-register load sends `0x00`
  instead of the fetched byte (`small_sync_fifo` clears its read register on flush). `KNOWN_TX_FLUSH_ZERO`
  pins that behaviour and `C_TX_FLUSH_ZERO` reaches it at step 13; see `docs/system/known-issues.md`.
- Covers: a TX-full error, a CTRL read, a byte received over `uart_rx` and read back (depth 110: one frame at
  the smallest divider is about 80 cycles), a byte shifted out, the flush case above. RX full and overrun take
  four or five frames, past the cover depth; the cocotb UART suites reach them.

| task | mode | result |
|---|---|---|
| `soc`, `generic` | prove, k-induction depth 20 | **pass** (about 5 s each) |
| `cover` | cover, depth 110 | all reached (about 2 min) |

Mutants (19 Dec 2026). Caught in the base case: an empty RX read answered OKAY, CTRL low byte written from any
lane, a one-cycle ERROR; FIFO read data from the write pointer; flush keeping the read register; `empty` never
set; TX data accepted while full. A full RX FIFO overwritten by a received frame makes the proof fail at
induction (filling the FIFO takes four frames, past the base-case depth), so it is caught but without a trace.
`full` set on a simultaneous read and write is equivalent: the pointers cannot meet then.

## Clock-domain crossing: `cdc/apb_bridge_cdc.sby`

Two things cross between `jtag_tck` and `clk_soc`: the DMI bus from the DTM to the debug module, through
Hazard3's `hazard3_apb_async_bridge`, and `dmihardreset_req`, a `jtag_tck` flop that resets the `clk` side of the
bridge on its own through `hazard3_reset_sync` (`hw/rtl/cpu_ss.sv`; the debug module itself stays on `HRESETn`).
The base tasks prove the bridge; the `hr_*` tasks add the hard reset. `hw/pd/checks/cdc.py` checks the netlist
structurally (every capture flop is gated by the synchronised handshake); this proves the protocol.

- Two clocks with no relation (`multiclock on`): either may rise on any solver step.
- The synchronisers are replaced by `hazard3_sync_1bit_meta.v`, whose first stage may resolve to the old
  value for one cycle after its input changes, as a metastable flop can.
- Checked as invariants on every step: the crossing request register is stable while a transfer is
  outstanding; the destination captures it only while the source holds its request; the response register
  is idle while the source copies it; one destination transfer per source transfer, with the source's
  fields; the source gets back the destination's answer.

The hard reset (`HARDRESET`, tasks `hr_*`): the `clk`-side reset is a free input (`async2sync` applies it on the
step it asserts), as long as the RTL allows: it asserts after a `jtag_tck` edge and releases two `clk` edges after
a further `jtag_tck` edge. Around the bridge the SoC is assumed: `jtag_tck` no faster than `clk`, at least 15
`jtag_tck` cycles between DMI accesses (a real one needs an IR scan and a 41-bit DR scan), and a debug module
that never stalls (`hazard3_dm` ties `dmi_pready` to 1). What a reset in mid-transfer does, all reached by
`hr_cover`: the `clk` side can run the interrupted access a second time (`C_HR_DUP`), even after the `jtag_tck`
side has finished it, and the `jtag_tck` side can finish it with a stale response (`C_HR_STALE`). The debug
spec allows both (the access is abandoned); `docs/system/known-issues.md` says what a repeat does to the debug
module. Checked in every state: any capture sees a launch register unchanged for a whole `clk` period
(`CDC_CAPTURE_SAFE`), no new access starts while the `clk` side is busy (`CDC_NO_OVERLAP`), and once the bridge
is idle, transfers are one-for-one and correct again (`E2E_*`; `C_HR_RECOVER` reaches one).

| task | mode | result |
|---|---|---|
| `prove` | prove (`abc pdr`) | **pass** (unbounded, about 2 min) |
| `cover` | cover, depth 60 | all reached: two back-to-back transfers, an error response |
| `bmc` | bmc, depth 12 | pass |
| `hr_prove` | prove (`abc pdr`) | **pass** (unbounded, 28 min; in `make formal-deep`, not `formal-ci`) |
| `hr_cover` | cover, depth 60 | all reached (6 s): reset mid-transfer, duplicate, stale response, recovery |
| `hr_race` | bmc, depth 45, without the SoC assumptions | **fails** `CDC_NO_OVERLAP` (expected; not in CI) |

Mutants (19 Dec 2026): the request dropped before the ack is caught at step 7, the response taken before the
ack falls at step 17. Reloading the launch register mid-transfer is not caught, correctly: a legal APB source
holds its fields, so the reload writes the same value. Each SoC assumption is load-bearing: with 8 `jtag_tck`
cycles between accesses, or a debug module that may stall, `hr_prove` fails `CDC_NO_OVERLAP`.

Limits: the harness reads the design with yosys-slang so its hierarchical references (`dut.*`) resolve; with
`read -formal` they become undriven wires and the checks are vacuous. The `jtag_tck` side is not reset on its
own (`trst_n` is `HRESETn`).

### HREADYOUT cone check: `hready_cone.sh`

A structural companion to `NO_WDATA_PATH`: yosys walks the input cone of
`HREADYOUT` and `HRESP` in `ahb_spi_m` and `ahb_qspi`, stopping at flops and
latches, and fails if `HWDATA` is in it. It passes on the current RTL and fails
on the pre-`bfa680e` SPI master. Needs `yosys` with the slang plugin
(`YOSYS=`, `SLANG_PLUGIN=` override).

## Findings

The picorv32-era findings 1-10 are closed on this branch: 1, 2 and 7 by
#32, #33 and #38 (proven above), the rest by the replacement of picorv32 and
its `cpu_ss`. H-1 and H-2 are fixed (2026-12-15, jobs 10390 and 10391):

- H-1 by `052a550` and `62d516d`. A CPU reset request now waits for the bus:
  `block_r` stops address phases from being taken, the data phase in flight
  completes, and the reset is applied on that edge. The first version of the
  fix (`052a550`) held `c_hready` low while waiting. That broke
  `ERRS_IDLE_OKAY` and `ERRS_HREADYOUT_RESET` on the CPU port (job 10389),
  so `62d516d` leaves `c_hready` alone and lets the reset swallow the CPU's
  next address phase instead. The harness checks that with
  `SWALLOWED_RESETS`, and assumes `HBURST` SINGLE, as Hazard3 drives it.
  A bank switch cannot coincide with a RAM read replay; `BS_NOT_IN_REPLAY`
  asserts that.
- H-2 by `052a550`: a `DATA` store pushes its lanes within its own data
  phase, and a lane that meets a full FIFO is dropped with `OVERFLOW` set.

The original descriptions:

- **H-1. A CPU reset orphans an in-flight peripheral transfer** (`cpu_ss.sv`).
  `dph_ext` and the other data-phase registers are reset by `rst_n_cpu`. The
  debug module's hart reset and `ndmreset`, and the bank-switch reset when a
  peripheral transfer is pipelined behind the bank-switch write, reset the
  CPU while the peripheral bus is still in a data phase. `c_hready` is then
  `!read_wait` = 1 while the bus `HREADY` may be low, so the restarted CPU's
  first peripheral access can be issued into a wait state and take the old
  transfer's response. Wait states are real here: the SPI master's
  `push_stall` and the first cycle of every ERROR. Fails `EXT_OWNED` in
  `cpu … full` and `cpu … no_dm_reset`.
- **H-2. A TX store to a full SPI-master FIFO is stalled, not dropped**
  (`ahb_spi_m.sv`). When the TX FIFO is full at `push_start` or fills while
  lanes drain, `push_stall` ends (`&& !tx_full`) and OVERFLOW is set, but the
  lanes stay in `push_pending` and are pushed when space appears - contrary
  to the code comment ("the remaining lanes are dropped"). Until then
  `HREADYOUT` is low for *any* later SPI-master transfer, IDLE included,
  which is an AHB violation (`ERRS_IDLE_OKAY`), and the data arrives late
  after OVERFLOW already told firmware it was lost. Fails `soc … soc` and
  `soc … bmc`.

Minor, not formal failures (still open):

- `sw/src/config.h` still defines `AHB_SPI_S_BASE`; that window is unmapped
  now and returns ERROR.
- The external window (`0x8001_0000`) is tied off at the top level and reads
  OKAY with 0.

## CPU: riscv-formal on Hazard3

Hazard3 ships its own riscv-formal setup (`ip/hazard3/test/formal/riscv-formal`,
riscv-formal at 9612d35, with `tb/hazard3_rvfi_wrapper.v`). `cpu/hazard3/run.sh`
runs it against the configuration `cpu_ss` instantiates rather than Hazard3's
default:

- `make_wrapper.py` copies Hazard3's wrapper and rewrites its parameters to
  `cpu_ss`'s: RV32E, C, M (MUL_FAST=0, MULDIV_UNROLL=1), no A, no bit
  manipulation or Zcb, Xh3irq with `NUM_IRQS=2`, debug support with two
  breakpoint triggers. Each substitution must match exactly once, so a
  change to Hazard3's wrapper fails loudly.
- **RV32E.** riscv-formal has no RV32E ISA, so the `rv32imc` checks run with
  an assumption that retired instructions name only x0-x15
  (`rv32e_regs_ok()`). `checks_etrap.cfg` instead *asserts* that any
  instruction naming x16-x31 traps (`GROUPER_ETRAP`).
- **Debug.** The debug-request inputs are tied idle and the trigger CSRs
  (`0x7a0`-`0x7af`) are assumed untouched: an armed breakpoint makes a
  correct core trap where riscv-formal expects the instruction to retire.
- `checks.cfg` follows Hazard3's `checks_1port.cfg` (single-ported core,
  `ALTOPS`), with the M-extension checks at depth 45 so the sequential
  multiplier/divider can retire. Interrupts are free inputs, as upstream.
- **Liveness** runs on its own in `checks_live.cfg`, with interrupts held
  low (`GROUPER_NO_IRQ`) and a 15-110 window instead of upstream's 15-60.
  With interrupts free it fails, and the trace is not a hang: interrupt
  entry aborts an in-flight divide, which restarts from scratch, and with
  `MULDIV_UNROLL=1` a divide takes ~34 cycles, so interrupts arriving faster
  than that stop anything retiring. Upstream's `MULDIV_UNROLL=4` hides it.
  That is real core behaviour under an interrupt storm. It does not affect
  Grouper, whose only interrupts are the UART's level IRQs, which the
  handler clears by draining the FIFO. It is worth knowing before adding a
  faster interrupt source, such as a timer.

### Results (2026-12-14)

All checks pass on Grouper's configuration.

| Config | Checks | Result | Slowest |
|---|---|---|---|
| `checks.cfg` | 70 instruction checks (RV32EMC + Zicsr) | all PASS | `insn_div` 5 h 05 m, `insn_mulhsu` 4 h 43 m, `insn_divu` 4 h 24 m |
| `checks.cfg` | `reg`, `pc_fwd`, `pc_bwd`, `unique`, `causal`, `bus_imem`, `bus_dmem`, `bus_imem_fault`, `bus_dmem_fault` | all PASS | |
| `checks_etrap.cfg` | `causal` with x16-x31 asserted to trap | PASS | |
| `checks_live.cfg` | `liveness`, no interrupts | PASS | 3 min |

`checks.cfg` still generates `liveness` with interrupts free. It fails, as
explained above, and `checks_live.cfg` replaces it. The full suite took about
10 h with `JOBS=5` on an M-series Mac. The M-extension checks dominate the
runtime, because `MULDIV_UNROLL=1` makes each divide about 34 cycles deep.

## Adding a block

Instantiate `ahb_lite_pc` on the block's AHB port in a `<block>_fv.sv`
harness (subordinate: `ERRM=1`, `ERRS=0`), add a reference model for what the
block should do, and write a `.sby` that reads the RTL with `read_slang
-DFORMAL`. If k-induction fails while the base case passes, tie the model to
the DUT's internal state with invariants (see `INV_*` in the GPIO harness).
