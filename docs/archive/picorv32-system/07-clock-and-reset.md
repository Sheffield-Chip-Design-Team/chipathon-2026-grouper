::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 7. Clock and reset

One clock domain. `reset_controller` (`hw/rtl/common/reset_controller.sv`) asserts reset asynchronously and releases it while the SoC clock is gated off, then restarts the clock 8 cycles later. The reset passes through a named buffer, `u_glbl_rst_buf`, that the timing constraints attach a multicycle path to, so do not rename it.

Each GPIO input passes through a two-flop synchroniser unless its `SYNC_EN_N` bit is set. Bypassing it gives no metastability protection.

The bank switch also resets the CPU alone, for one cycle.
