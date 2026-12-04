# Formal verification

SymbiYosys checks for the CPU, the CPU's AHB bridge (`cpu_ss`), the AHB-Lite
fabric and the GPIO controller: riscv-formal for the ISA, and an open-source
AHB-Lite protocol checker for the bus.

```bash
source ~/Documents/EDAs/env.sh     # sby, yosys with read_slang, bitwuzla
make formal                        # the checks that must pass
make formal-all                    # also the tasks that track open findings
make formal-isa                    # riscv-formal on picorv32 (long)
sby -f hw/formal/gpio/ahb_gpio_ctrl.sby soc     # one task
```

Counterexamples land in `hw/formal/<block>/<sby>_<task>/engine_0/*.vcd`.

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
| `gpio … soc` | prove | `ahb_gpio_ctrl` with the manager `cpu_ss` really is (single IDLE/NONSEQ): every ERRS/RECS rule, zero-wait valid accesses (GRPR-GPIO-013), ERROR exactly on writes to `GPIO_IN`/reserved (GRPR-GPIO-008/-010), read data, and every register against an independent model. Reset values from the spec (`GPIO_ALTSEL=0x000F`, GRPR-SOC-027/-028) **except `GPIO_IE`**, which uses the RTL's `0x0007` under the labelled waiver `FV_IE_RESET_RTL` (finding 7) | **pass** (unbounded) |
| `gpio … soc_spec` | prove | `soc` with `GPIO_IE`'s spec reset value (0) | **fail**: finding 7 |
| `gpio … generic` | prove | `soc` against any legal AHB-Lite manager | **fail**: finding 2 |
| `interconnect … ship_mapped` | prove | 6-slot fabric: decode against the firmware map, one-hot select, fan-out, response/read-data routing, HREADY routing, default IDLE response, CPU-side ERRS | **pass** (unbounded) |
| `interconnect … debug_mapped` | prove | the same for the 7-slot `DEBUG_PERIPH` fabric | **pass** (unbounded) |
| `interconnect … ports_bmc` | bmc 20 | `ship_mapped` plus every ERRM rule on every peripheral port | **pass** |
| `interconnect … ship` / `debug` | prove | as above, unmapped addresses included | **fail**: finding 1 |
| `cpu_ss … cpu` | bmc 28 | `cpu_ss` as `digital_ss` builds it (`NUM_IRQ=2`) with the real picorv32 running any program, debug port idle, against a reference built from the requesters' own outputs (picorv32 look-ahead, `dbg_ctrl` request), not `cpu_ss`'s mux: every ERRM/RECM rule as an AHB-Lite manager; every access routed to exactly the ROM/RAM/bank-switch/AHB target its address and bank select (word address, write strobes, write data); AHB address, direction and size are the requester's; every CPU AHB completion is a data phase it issued, reads return HRDATA, ROM/RAM/bank-switch reads return their own data; HWDATA carries the owner's store data; bank switch changes only on a write to `0x7fff_fffc`; the bus-error IRQ (IRQ 2) fires exactly on the completing cycle of an ERROR to a CPU-owned transfer, once per transfer | **pass** |
| `cpu_ss … cover` | cover 28 | CPU AHB read and write, CPU RAM read, bank switch, RAM at 0 after a switch, the bus-error IRQ on a CPU transfer, a debug-issued AHB data phase completing with and without ERROR, and a STEP and a RESUME the debug unit actually carries out | **pass** (steps 9-12) |
| `cpu_ss … dbg` | bmc 28 | `cpu` plus any debug-port command sequence; debug AHB accesses carry the host command's exact address and size; a debug-sourced ERROR does not raise IRQ 2 (GRPR-DBG-017) | **fail**: findings 3, 4, 9, 10 |
| `cpu_ss … dbg_noovl` | bmc 28 | `dbg` with the debug unit never starting a transfer while a CPU AHB transfer is outstanding, which separates finding 4 from the rest | **fail**: findings 3, 8, 9, 10. With `--keep-going` every failing property was traced (2026-12-04): `DBG_COMPLETION_OWNED`/`DBG_READ_DATA` and `ERRM_HTRANS_WAIT`/`CTRL_WAIT`/`HWDATA_WAIT` are 3; `CPU_COMPLETION_OWNED`/`CPU_READ_DATA`/`CPU_RAM_DATA`/`CPU_BS_DATA`/`CPU_ROM_DATA` are 8 (with 3 for the ROM one); `BANK_SWITCH`/`ROUTE_ROM`/`ROUTE_RAM` and `AHB_WRITE_DATA` are 9; `BUS_ERROR_IRQ` is 10 |
| `cpu_ss … cpu_fetch` | bmc 28 | `cpu` without the "no instruction fetch from the AHB aperture" assumption | **fail**: finding 5 |

Every harness asserts reset in the first cycle and lets it reassert at any
later cycle. The `cpu_ss` tasks assume at most 3 wait states per AHB transfer
(`MAX_WAIT_STATES`), and are bounded: an error reachable only after more than
28 cycles is not covered.

The `*_mapped` tasks assume the CPU never issues NONSEQ/SEQ to an unmapped
address, which takes the default subordinate out of play so the rest of the
fabric can be proven while finding 1 stands.

### Mutation checks (2026-11-30, extended 2026-12-03)

Each mutant is one deliberate RTL bug in a scratch copy; the check must fail.

| Mutant | Caught by |
|---|---|
| debug slot decoded at `32'hf8000_2000` (the real typo) | `XBAR_DECODE` slot 6, step 2 |
| interconnect `HREADY` mux keyed on `hsel` instead of `mux_sel` | `XBAR_DEFAULT_IDLE`, step 2 |
| GPIO `RESET_ALTSEL = 0` | `GPIO_ALTSEL_REG`, step 2 |
| GPIO read-only mask also gating `GPIO_OE` | `GPIO_OE_REG`, step 5 |
| `cpu_ss` AHB reads take `rom_rdata` | `CPU_READ_DATA`, step 10 |
| `cpu_ss` every access also issued on AHB | `ERRM_HTRANS_WAIT`, step 8 |
| `cpu_ss` halfword accesses sent with word `HSIZE` | `AHB_SIZE`, step 9 |
| `cpu_ss` ROM and RAM swapped at address 0 | `ROUTE_ROM` / `ROUTE_RAM`, step 4 |
| `cpu_ss` bus-error IRQ raised on the first (HREADY-low) ERROR cycle | `BUS_ERROR_IRQ`, step 10 |
| `cpu_ss` debug accesses always sent with word `HSIZE` | `DBG_AHB_ADDR_SIZE`, step 10 (`dbg_noovl`) |
| picorv32 `sub` computes `add` | riscv-formal `insn_sub`, step 9 |
| picorv32 drops writes to x15 | riscv-formal `reg` (not `insn_addi`, by design), step 20 |

The `HSIZE` and ROM/RAM mutants passed an earlier version of the `cpu_ss`
harness; the routing, size and read-data properties were added for them. The
two picorv32 mutants were re-run on 2026-12-03 with the current wrapper
(reset stretch, `waitirq` hook) and are still caught.

## Open findings

1. **Default subordinate gives a one-cycle ERROR** (`interconnect_ss.sv`).
   A NONSEQ to an unmapped address returns HRESP high with HREADY already
   high (`invalid_addr_r` drives HRESP, nothing drives HREADY low). IHI 0033C
   5.1.3 requires two cycles so the manager can cancel the next transfer.
   Fails `ERRS_ERROR_1ST_CYCLE`; the RTL's own TODO notes it.
2. **BUSY treated as a transfer** (`ahb_gpio_ctrl.sv`: `access` uses
   `HTRANS != HTRANS_IDLE`). IHI 0033C 3.2: BUSY must be ignored and get a
   zero-wait OKAY. Not reachable in this SoC - `cpu_ss` never issues BUSY -
   but wrong for any bursting manager. Both directions are affected: a BUSY
   with HWRITE low is executed as a read (`read_enable_r`), with HWRITE high
   as a write (and gets ERROR on a reserved offset). The same pattern is in
   `ahb_stub_slave.sv`, `ahb_conn_buff.sv` and `ahb_debug.sv`; `ahb_qspi.sv`
   uses `HTRANS[1]`, which is right.
3. **Debug-port AHB accesses complete in their address phase** (`cpu_ss.sv`,
   `dbg_ready`). `mem_ready` defaults to 1 when no `*_sel_r` is set, so a
   debug transfer to the AHB aperture gets `dbg_ready` in the same cycle as
   its NONSEQ - before the data phase. A debug read returns `mem_rdata` of
   that cycle (the ROM's output), not HRDATA; a debug write is reported done
   before HREADY/HRESP, so its ERROR is not seen. RAM reads have the
   `dbg_ram_read_pending` fix for exactly this; AHB has none. Fails
   `DBG_COMPLETION_OWNED` / `DBG_READ_DATA` with no CPU/debug overlap at all.
   It also breaks the manager side of the protocol: with the debug unit
   already "done", a (frozen) CPU look-ahead can put a NONSEQ on the bus
   during the debug transfer's wait state, and since `HTRANS` is picorv32's
   one-cycle look-ahead, not a held address phase, that NONSEQ is withdrawn
   before it is accepted (`ERRM_HTRANS_WAIT` / `ERRM_CTRL_WAIT`, 3.7.1).
4. **CPU and debug completions are swapped when their AHB transfers
   overlap** (`cpu_ss.sv`). Completion is routed by who owns the mux when it
   arrives (`cpu_mem_ready = mem_ready && !dbg_bus_active`), not by who
   issued the transfer, so with a CPU data phase outstanding when a debug
   transfer starts, the debug unit takes the CPU's completion and the CPU
   later takes the debug unit's - wrong read data both ways, and HRESP
   charged to the wrong requester. Fails `CPU_COMPLETION_OWNED`,
   `CPU_READ_DATA` and `AHB_WRITE_DATA`; reached 10 cycles from reset with
   REG_WRITE, LOCK, WRITE on the debug port. `HWDATA` and the bank-switch
   decode also choose between the two on `dbg_own` - the whole lock - rather
   than on who owns the data phase, the same distinction the address mux was
   already fixed for; finding 9 is that, traced.
5. **Instruction fetch from the AHB aperture breaks AHB-Lite** (`cpu_ss.sv`,
   `HTRANS`). `HTRANS` is picorv32's look-ahead, which for instruction
   prefetch can repeat for the same word and can be asserted for a word
   picorv32 then takes from its prefetch buffer: a NONSEQ appears during a
   wait state and is dropped before it is accepted (3.7), and spurious reads
   reach peripherals. Firmware does not execute from `0x8000_0000`+, so the
   main tasks assume it; `cpu_fetch` keeps the finding visible.
6. **RV32E register encodings x16-x31 are not trapped** (picorv32 as
   configured by `cpu_ss`: `ENABLE_REGS_16_31=0`, `ENABLE_IRQ_QREGS=1`). The
   register indices are 5 bits wide (`regindex_bits` = 4 + 1 for the q
   registers) and taken straight from the instruction, so x16-x19 alias the
   IRQ q-registers (q0 holds the IRQ return address) and x20-x31 index past
   the 20-entry register file. `CATCH_ILLINSN` does not catch them. RV32E
   reserves these encodings and `-mabi=ilp32e` never emits them, so this
   only matters for corrupted or wrongly built code. Found while setting up
   riscv-formal (`picorv32.v` decode of `decoded_rd`/`rs1`/`rs2`).
   It is also reachable from a *legal* encoding: picorv32 runs FENCE through
   its normal execute path and writes 0 to the register named by FENCE's
   `rd` field, which the RISC-V spec reserves and requires implementations to
   ignore. riscv-formal's interrupt configuration shows it directly: a FENCE
   with `rd`=16 reports a write of 0 to x16, i.e. it clears q0, the IRQ
   return address. Upstream picorv32 behaviour; rv32imc has no FENCE check,
   so riscv-formal does not flag it as an instruction failure.
7. **`GPIO_IE` reset value: RTL `0x0007`, specification 0**
   (`ahb_gpio_ctrl.sv` `RESET_IE`). The GPIO Mux register map lists
   `GPIO_IE` reset `0x0000_0000`, GRPR-GPIO-012 requires the register-map
   reset values, and open item GPIO-SPEC-001 reasons from a reset value of 0;
   the RTL enables pads 0-2's input buffers at reset. One of the two needs to
   change. Fails `GPIO_IE_REG` in `gpio … soc_spec`. (Related: the same
   register map lists `GPIO_ALTSEL` reset 0, contradicting the spec's own
   "Pads 0-3 are the exception" text and GRPR-SOC-027/-028; the harness
   follows the SoC requirements there, and the register map needs updating.)
8. **A freeze lock taken during a CPU access loses its response**
   (`cpu_ss.sv`: `cpu_mem_ready = mem_ready && !cpu_freeze`, and the
   `mem_rdata`/`mem_ready` mux defaulting to ROM). The debug unit takes a
   freeze-style lock while a CPU AHB read is in flight. The data phase
   completes during the freeze, so the CPU does not see it, and `ahb_sel_r`
   clears. When the lock is released the CPU is still waiting; `mem_ready` is
   now the ROM/RAM default of 1 and `mem_rdata` is `rom_rdata`, so the load
   completes with ROM data instead of `HRDATA`. That breaks GRPR-DBG-020
   (release from a freeze leaves architectural state unchanged) and the
   stall GRPR-DBG-043 describes. In the trace the CPU also put the access on
   the bus while already frozen. Fails `CPU_COMPLETION_OWNED` /
   `CPU_READ_DATA` in `cpu_ss … dbg_noovl`. Not only AHB: a RAM read
   (`ram_sel_r` lasts one cycle) and a bank-switch register read (`bs_sel_r`)
   taken while frozen complete on release with `rom_rdata` as well
   (`CPU_RAM_DATA`, `CPU_BS_DATA`).
9. **The debug-side write registers are stale and shared**
   (`cpu_ss.sv`: `dbg_wdata_r`/`dbg_addr_r`/`dbg_wstrb_r`). They load on
   every `mem_la_write` - the CPU's stores as well as the debug unit's - and
   reads never clear them, yet `HWDATA` and the bank-switch decode use them
   for the whole of `dbg_own`. Two consequences, both traced in
   `cpu_ss … dbg_noovl`:
   - **A read of the bank-switch register switches the bank and resets the
     CPU.** `bank_switch_write` under `dbg_own` is `bs_sel_r &&
     dbg_wstrb_r[0] && dbg_addr_r == 0x7fff_fffc`, and `bs_sel_r` is set by
     reads too. Once any store to `0x7fff_fffc` has happened (the bootloader
     makes one), a later read of `0x6000_0000`-`0x7fff_ffff` while the debug
     unit holds a lock - a debug read under a freeze, or the CPU's own read
     while stepping - rewrites the bank from the stale data and pulses the
     CPU reset. Reading the bank state from the debug port is enough to
     reset the CPU, under a freeze too, which GRPR-DBG-020/-021 exist to
     prevent. Fails `BANK_SWITCH`, `ROUTE_ROM`, `ROUTE_RAM`.
   - **A debug write's data can be replaced by a CPU store.** If the CPU's
     look-ahead store lands during the debug write's data phase (possible
     because of finding 3), `dbg_wdata_r` takes the CPU's data and the debug
     write puts it on `HWDATA`. Fails `AHB_WRITE_DATA`.
10. **A debug-sourced AHB ERROR raises the CPU's bus-error IRQ**
   (`cpu_ss.sv`: `irq_int[2]` is `bus_error`, which is
   `ahb_sel_r && HRESP && HREADY` with no owner qualification). A debug
   access to an unmapped AHB address interrupts the program the host is
   debugging; GRPR-DBG-017 forbids it. It is independent of finding 3: even
   once the debug unit waits for its data phase, nothing keeps the error
   off IRQ 2. Fails `BUS_ERROR_IRQ` / `DBG_ERROR_NO_IRQ`. (An earlier
   version of `DBG_ERROR_NO_IRQ` keyed on the debug unit's request, which
   finding 3 drops before the data phase; it passed without ever seeing a
   debug data phase, and is now keyed on the data phase's owner.)

## CPU: riscv-formal

`cpu/riscv-formal/` runs YosysHQ's **riscv-formal** - the official formal
suite for RISC-V cores, whose reference core is picorv32 - against this
repo's fork, built with `cpu_ss`'s exact parameters (`wrapper.sv`).

- **RV32E.** riscv-formal has no RV32E instruction set, so the official
  `rv32imc` checks run with the wrapper restricting retired instructions to
  RV32E encodings (x0-x15) - the same mechanism as upstream's
  `PICORV32_CSR_RESTRICT`.
- **Reset.** riscv-formal holds reset for one cycle, which is too short for
  `picorv32_pcpi_mul`: its `instr_*`/`pcpi_wait` registers keep their
  arbitrary initial values and launch a "ghost" multiply whose late result
  completes an unrelated MUL/DIV. The wrapper holds the core in reset for 3
  more cycles, as the SoC does (many HRESETn cycles, then `cpu_rst_n`).
  Checks that trigger at a fixed cycle were moved later to match, and
  DIV/DIVU/REM/REMU get depth 48: the sequential divider takes ~32 cycles, so
  at depth 20 no divide can retire and the check is vacuous (PREUNSAT).
- **Liveness and `waitirq`.** With `irq` tied off, picorv32's `waitirq`
  legitimately waits forever. It never retires, so the retire-time custom-0
  exclusion cannot see it; the liveness check excludes it at decode instead
  (`waitirq_decoded` in `wrapper.sv`, tied to `instr_waitirq` by
  `checks.cfg`'s `[script-link]`, since open-source yosys has no
  hierarchical references).
- **Fixed DIV/REM reference models.** riscv-formal's own non-`ALTOPS` models
  for DIV and REM (`insns/insn_div.v`, `insn_rem.v` at c992aa6) compute the
  signed result as one arm of a `?:` whose other arms are unsigned, so
  Verilog evaluates it unsigned (`0xdffffffc / -1` gives 0, not
  `0x20000004`). Upstream never runs them, because its picorv32 config uses
  `ALTOPS`. `cpu/riscv-formal/insns/` holds corrected copies and `run.sh`
  points the generated checks at them. This is a riscv-formal bug, not a
  GrouperSoC one.
- **Four configurations** (`run.sh` runs `checks_mul` and `checks_div` only with `ARITH=1`):

  | Config | What | Arithmetic |
  |---|---|---|
  | `checks.cfg` | every rv32imc instruction except MUL*, register file, PC, causality, uniqueness, liveness (80-cycle window), CSRs, cover | DIV/REM under `ALTOPS` (upstream practice: control path only) |
  | `checks_mul.cfg` | MUL, MULH, MULHSU, MULHU | real - the sequential multiplier has no `ALTOPS` variant |
  | `checks_div.cfg` | DIV, DIVU, REM, REMU | real |
  | `checks_irq.cfg` | every instruction except MUL* plus register/PC/causal/unique checks with the `irq` input free and picorv32's custom-0 IRQ instructions allowed; the cover check must take an interrupt | DIV/REM under `ALTOPS` |

- **What stays outside the model.** picorv32's custom-0 IRQ instructions
  (getq, setq, retirq, maskirq, timer, waitirq) are not standard RISC-V and
  have no riscv-formal model: they are allowed in `checks_irq.cfg` but not
  checked themselves. The q-registers appear as x16-x19 in this RV32E build
  and interrupt entry writes them without an RVFI report, so the interrupt
  config assumes no retired instruction reports a write to x16 or above;
  x0-x15 stay fully checked. Misaligned accesses are excluded
  (`RISCV_FORMAL_ALIGNED_MEM`, as upstream).
- `run.sh` stages the core as `cores/grouper_picorv32` in the riscv-formal
  checkout (pinned commit in the script; `RISCV_FORMAL_CORE` picks another
  folder name), runs `checks.cfg` and `checks_irq.cfg`, and prints a summary
  (`make formal-isa`). `ARITH=1` (`make formal-isa-arith`) adds the two
  real-arithmetic configs after them; see the results below for how long
  those take.

### Results (2026-12-01 to 2026-12-04, riscv-formal c992aa6, boolector/bitwuzla)

| Config | Result |
|---|---|
| `checks.cfg` | **83 / 83 pass**, including liveness and every CSR check |
| `checks_irq.cfg` | **72 / 72 pass**, cover reaches an instruction retired with `rvfi_intr` |
| `checks_div.cfg` | DIVU **pass** (2 h 05 min), REMU **pass** (9 h 47 min), REM **pass** (11 h 47 min). DIV: no result after 63 h |
| `checks_mul.cfg` | MUL, MULH, MULHSU, MULHU: no result after 65 h |

A clean `run.sh` run (the default `checks.cfg` + `checks_irq.cfg`) took
38 min at `JOBS=4` and reported 155 passed, 0 failed. No check failed. The
unfinished real-arithmetic checks have no counterexample, but they are not
proofs either: the solver is still on the final step. Real 32-bit multiply and
divide are a known weak spot for SMT solvers, which is why riscv-formal
offers `ALTOPS`. So DIVU's, REMU's and REM's arithmetic is proven; the other five
instructions have their decode, operands, write-back and timing proven under
`ALTOPS` in both main configs, but their arithmetic is not proven.

## Adding a block

Instantiate `ahb_lite_pc` on the block's AHB port in a `<block>_fv.sv`
harness (subordinate: `ERRM=1`, `ERRS=0`), add a reference model for what the
block should do, and write a `.sby` that reads the RTL with `read_slang
-DFORMAL`. If k-induction fails while the base case passes, tie the model to
the DUT's internal state with invariants (see `INV_*` in the GPIO harness).
