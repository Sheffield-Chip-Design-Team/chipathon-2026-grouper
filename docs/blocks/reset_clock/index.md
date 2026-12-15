---
title: "Clocks and resets"
---

One 10 MHz board clock drives the SoC. `grouper_soc_top` gates it in `reset_controller`, so that the reset can be
released while the clock is stopped. JTAG `TCK` is used only inside the debug transport.
[Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  CLK([clk pad, 10 MHz]) --> RC[reset_controller<br/>CTR_WIDTH = 3]
  RST([rst_n pad]) --> RC
  RC -- clk_soc via clk_gate<br/>icgtp_4 under GF180_ICG --> SOC[digital_ss and GPIO synchronisers]
  RC -- rst_n_ctrl --> BUF[u_glbl_rst_buf<br/>buf_16 root] -- rst_n_soc --> SOC
  SOC --> CPUR[cpu_ss: rst_n_cpu<br/>CPU-only reset gate]
  TCK([jtag_tck]) --> DTM[hazard3_jtag_dtm]
```

| Domain | Clock | Reset | Contents |
| --- | --- | --- | --- |
| SoC | `clk_soc` (gated `clk`) | `rst_n_soc` | everything in `digital_ss` |
| CPU | `clk_soc` | `rst_n_cpu` = `rst_n_soc` and not `rst_go_r` | Hazard3 core and `cpu_ss` data-phase state ([cpu_ss](../cpu_ss/index.md#reset-waits-for-the-bus)) |
| JTAG | `jtag_tck` | `rst_n_soc` as `trst_n` | DTM TAP; crosses to `clk_soc` inside the DTM |
| Peripheral clock gates | `clk_gate` inside UART and SPI master | `rst_n_soc` | parts of those blocks run on a locally gated clock |

## Reset release

Reset asserts asynchronously everywhere the moment the pad goes low. The release is sequenced, eight clocks per step:

![reset_controller release sequence](../../assets/waves/reset_sequence.svg)

The controller synchronises the pad release, then steps through five states. It runs the clock briefly *in* reset,
so synchronous-reset logic such as the macros and reset synchronisers sees edges. It then stops the clock, releases
reset with no clock running, and restarts the clock. Because no clock edge is near the release, the ~1000
asynchronous reset pins need not meet single-cycle recovery and removal. The SDC instead hangs a multicycle exception
(`-setup 8 -hold 7`) on the root buffer `u_glbl_rst_buf.u_rst_buf.u_buf/Z`. That instance name is load-bearing: if the
pin is not found, STA prints a warning and the exception is not applied.

`rst_request` is tied to 0: nothing in this build asks for a whole-chip reset. The debug module's `ndmreset` resets
only the CPU.

## GPIO input synchronisers

Each of the 20 GPIO inputs passes through a 2-flop synchroniser on `clk_soc` in `grouper_soc_top` before reaching the
GPIO controller or a peripheral. `GPIO_SYNC_EN_N` bypasses it per pad, a deliberate CDC opt-out for signals that are
already synchronous or need the lower latency. No metastability guarantee is made for a bypassed pad. `uart_rx` has
its own synchroniser inside the UART.
