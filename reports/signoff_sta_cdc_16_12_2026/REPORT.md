# Timing margin, constraints, reset/clock and CDC checks on `final/` (2026-12-16)

Design: `main` @ `aa06178`, hzfix signoff (`final/odb`, `final/sdc`, `final/spef/{max,min,nom}`).
Scripts (`hw/pd/checks/`):

```bash
hw/pd/checks/run_sta_derate.sh        # OpenROAD; 3 corners x derate 0/3/5/7/10%, ~3 min
hw/pd/checks/run_rst_clk_cdc.sh       # clock/reset trace + clk<->jtag_tck crossings, ~1 min
CDC_NEGATIVE=1 python3 hw/pd/checks/cdc.py final/nl/grouper_soc_chip_core.nl.v   # self-test: must flag all 73
```

## 1. Timing margin under on-chip variation (OpenROAD STA)

**Correction to the earlier sign-off list:** sign-off already applies a ±5% derate. `TIME_DERATING_CONSTRAINT` puts
`set_timing_derate -early 0.95 / -late 1.05` in the SDC (`final/sdc` lines 515–516). The baseline reproduces
sign-off's max_ss setup (+0.155 ns) and all three hold figures exactly. At nom_tt and min_ff the setup worst slack
here (+24.0 / +26.4 ns) is below sign-off's (+26.4 / +27.8 ns), because this run includes the `asynchronous` path
group: the worst path is a reset recovery check, `u_cpu_rst_sync` to `muldiv`. That's a wider check, not a
different result. Each row below is a separate OpenROAD run, with the derate replacing the SDC's 5%.

| Derate | max_ss setup WNS | max_ss violators | min_ff hold WNS | min_ff violators | nom_tt hold WNS |
|---|---|---|---|---|---|
| 3% | +2.246 ns | 0 | +0.300 ns | 0 | +0.717 ns |
| **5% (sign-off)** | **+0.155 ns** | 0 | **+0.189 ns** | 0 | +0.522 ns |
| 7% | −1.935 ns | 32 | +0.077 ns | 0 | +0.328 ns |
| 10% | −5.071 ns | 62 | −0.091 ns | 6 | +0.037 ns |

Setup at nom_tt and min_ff has more than 23 ns of slack at every derate. Hold at max_ss has at least +0.3 ns.

- **Setup.** Every violator ends in the Hazard3 register file (`core.regs`; 5 more in `csr_u` at 10%). The worst path starts at `frontend._2072_` and takes about 96 ns of data path through decode/ALU at max_ss into the regfile write.
  - Setup scales with the clock period, so it has a fallback on the bench:
    - 7% → needs a 101.9 ns period (9.8 MHz);
    - 10% → needs a 105.1 ns period (9.5 MHz).
  - A 9 MHz board clock covers 10% OCV at the slow corner with margin. At typical silicon (nom_tt) there are 24 ns spare.
- **Hold.** This doesn't scale with frequency, so it's the one to watch.
  - The 6 violators at 10% are `cpu_ss.dph_addr[23..28]`, launched from `u_cpu.bus_hold_aph`. The clock skew on that pair is 1.45 ns.
  - The worst is −0.091 ns.
  - At 7%, hold still passes at every corner (+0.077 ns at min_ff).
- **Reading it.** The design is clean at the 5% the flow signs off with. It tolerates about 6–7% before setup needs a slower clock, and about 8–9% before hold at the fast corner goes negative. A flat 10% OCV on top of corner libraries is pessimistic for a mature 180 nm process. The residual risk is fast-corner hold on six address bits, by tens of picoseconds.

## 2. Constraint coverage (`check_setup -verbose`, all three corners identical)

- **No unclocked flops, no combinational loops, no generated-clock or multiple-clock problems.**
- **21 unconstrained endpoints.** All are the first stage of an input synchroniser: `gen_gpio_sync[0..19]._0_/D` and `u_uart_rx.u_sync._0_/D`. That's intended: the SDC false-paths `uart_rx` and `gpio_*_IN` as asynchronous inputs.
- **`jtag_tdo_IN` has no input delay.** This is the input side of the TDO pad and isn't connected to anything in the netlist. Harmless.
- **The reset-root multicycle resolved** to `u_grouper_soc_top.u_glbl_rst_buf.u_rst_buf.u_buf/Z` (setup 8, hold 7).

## 3. Clock and reset trace (every flop in `final/nl`, through buffers, inverters and clock gates)

| Clock root | Flops | Notes |
|---|---|---|
| `clk`, through the root gate `u_reset_controller.u_clk_gate.u_icg` | 2,769 | 1,785 of them also through a synthesis clock gate |
| `clk`, ungated | 13 | exactly the reset controller (state, counter, `clk_en`, `rst_n_ctrl`, its 2-flop sync), which has to run while `clk_soc` is gated |
| `jtag_tck`, rising | 149 | 114 through a synthesis clock gate |
| `jtag_tck`, falling | 1 | TDO output flop (`dffnrnq`) |

No latches, no inverted clocks apart from TDO, and no flop clocked from logic.

| Async reset/set source | Flops |
|---|---|
| `rst_n_ctrl` (reset controller output, through `u_glbl_rst_buf`) | 1,123 |
| `u_cpu_rst_sync` output (CPU reset, includes the #44 bank-switch reset) | 905 |
| `u_dmi_rst_sync` output (DTM bridge) | 45 |
| `u_reset_controller.u_sync` output (the controller itself) | 11 |
| `rst_n` port directly | 2 (the controller's own synchroniser) |
| a NOR gate | 4 (see below) |
| no reset | 842 (`dffq`; the equivalence check covers their function) |

- **The 4 flops reset from logic** are the first two stages of `u_cpu_rst_sync` and of `u_dmi_rst_sync`. RTL: `rst_n_in = HRESETn && !rst_go_r` and `HRESETn && !dmihardreset_req`.
  - Each NOR has exactly two inputs, both flop outputs: `rst_n_ctrl`, and `rst_go_r` or `dmihardreset_req`.
  - That's Hazard3's own reset synchroniser pattern: asynchronous assert, synchronous release.
  - A glitch would need both flops to switch in opposite directions at once. Even then the worst case is an extra full reset of that domain. Accepted.
- **Every other reset comes from a flop output**, so no reset is generated by multi-input logic.

## 4. Clock-domain crossings (`clk` ↔ `jtag_tck`)

For every flop, the flops feeding its D input through logic were collected. Every arc between the two domains ends inside `hazard3_apb_async_bridge`:

| Direction | Arcs | Synchroniser input | Data-capture flops | Qualified by the synchronised handshake |
|---|---|---|---|---|
| `jtag_tck` → `clk` | 41 | 1 (`sync_req`) | 40 | 40/40, through their clock-gate enable |
| `clk` → `jtag_tck` | 34 | 1 (`sync_ack`) | 33 | 33/33, through their clock-gate enable |

- **Each data register loads only under a clock-gate enable** that comes, within the capturing domain, from that side's synchroniser. That's the bundled-data handshake working as designed.
- **The check has teeth:** with the synchronisers swapped (`CDC_NEGATIVE=1`), all 73 flops are reported unqualified.
- **No other path crosses domains.** Pad inputs reach `clk` only through the 2-flop synchronisers, with the `GPIO_SYNC_EN_N` bypass as the documented exception.

## Related

- Logic equivalence of `final/nl` against the RTL: `reports/lec_ace_hz_16_12_2026/REPORT.md`.
