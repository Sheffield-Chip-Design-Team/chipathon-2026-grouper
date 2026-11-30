# Formal verification

SymbiYosys proofs for the AHB-Lite fabric and the GPIO controller, built on an
open-source AHB-Lite protocol checker.

```bash
source ~/Documents/EDAs/env.sh     # sby, yosys with read_slang, bitwuzla
make formal                        # the proofs that must pass
make formal-all                    # also the tasks that track open findings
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
| `ERRM_BURST_LENGTH` | 3.6 | fixed-length bursts run to length unless an ERROR occurred |
| `ERRM_HTRANS_WAIT` | 3.7.1 | only IDLE→NONSEQ, BUSY→SEQ (fixed), BUSY→any (INCR) during waits |
| `ERRM_HADDR_WAIT` | 3.7.2 | address held during waits (not IDLE, not after ERROR) |
| `ERRM_CTRL_WAIT` | 3.7.2, 3.4, 3.8 | control held during waits |
| `ERRM_HWDATA_WAIT` | 6.1.1 | write data held on the used lanes until HREADY |
| `ERRM_HREADY_ROUTE` | 4.3 | a subordinate sees its own HREADYOUT on HREADY while it owns the data phase (`AHBLitePC_Interconnect=0` only) |
| `RECM_IDLE_ALIGN` | 3.6 | IDLE addresses aligned |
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

## Proofs

| Task | Mode | What it proves | Status |
|---|---|---|---|
| `gpio … soc` | prove | `ahb_gpio_ctrl` with the manager `cpu_ss` really is (single IDLE/NONSEQ): every ERRS/RECS rule, zero-wait valid accesses, ERROR exactly on writes to `GPIO_IN`/reserved, read data, and every register against an independent model including the spec reset values (`GPIO_ALTSEL=0x000F`, `GPIO_IE=0x0007`, GRPR-SOC-027/-028) | **pass** (unbounded) |
| `gpio … generic` | prove | the same against any legal AHB-Lite manager | **fail**: finding 2 |
| `interconnect … ship_mapped` | prove | 6-slot fabric: decode against the firmware map, one-hot select, fan-out, response/read-data routing, HREADY routing, default IDLE response, CPU-side ERRS | **pass** (unbounded) |
| `interconnect … debug_mapped` | prove | the same for the 7-slot `DEBUG_PERIPH` fabric | **pass** (unbounded) |
| `interconnect … ports_bmc` | bmc 20 | `ship_mapped` plus every ERRM rule on every peripheral port | **pass** |
| `interconnect … ship` / `debug` | prove | as above, unmapped addresses included | **fail**: finding 1 |

The `*_mapped` tasks assume the CPU never issues NONSEQ/SEQ to an unmapped
address, which takes the default subordinate out of play so the rest of the
fabric can be proven while finding 1 stands.

Mutation check (2026-11-30): reintroducing the `32'hf8000_2000` debug-slot
typo fails `XBAR_DECODE` on slot 6; setting `RESET_ALTSEL` to 0 fails
`GPIO_ALTSEL_REG`. Both at step 2.

## Open findings

1. **Default subordinate gives a one-cycle ERROR** (`interconnect_ss.sv`).
   A NONSEQ to an unmapped address returns HRESP high with HREADY already
   high (`invalid_addr_r` drives HRESP, nothing drives HREADY low). IHI 0033C
   5.1.3 requires two cycles so the manager can cancel the next transfer.
   Fails `ERRS_ERROR_1ST_CYCLE`; the RTL's own TODO notes it.
2. **BUSY treated as a transfer** (`ahb_gpio_ctrl.sv`: `access` uses
   `HTRANS != HTRANS_IDLE`). IHI 0033C 3.2: BUSY must be ignored and get a
   zero-wait OKAY. Not reachable in this SoC - `cpu_ss` never issues BUSY -
   but wrong for any bursting manager. The same pattern is in
   `ahb_stub_slave.sv`, `ahb_conn_buff.sv` and `ahb_debug.sv`; `ahb_qspi.sv`
   uses `HTRANS[1]`, which is right.

## Adding a block

Instantiate `ahb_lite_pc` on the block's AHB port in a `<block>_fv.sv`
harness (subordinate: `ERRM=1`, `ERRS=0`), add a reference model for what the
block should do, and write a `.sby` that reads the RTL with `read_slang
-DFORMAL`. If k-induction fails while the base case passes, tie the model to
the DUT's internal state with invariants (see `INV_*` in the GPIO harness).
