::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 8. Verification

| Level | Where | Tool |
| --- | --- | --- |
| Block | `hw/tb/<block>/` | cocotb |
| UART, UVM style | `hw/dv/` | pyuvm |
| Top level, directed | `hw/tb/top/test_soc.py` | cocotb |
| Top level, console | `hw/tb/top/grouper_soc_hello_tb.sv` | SystemVerilog |
| Gate level (hardened netlist) | `hw/pd/gl/gls_job.sh` | cocotb, Icarus |

`.github/sim-ci-targets.yaml` is the list of what CI runs. `ahb_uart_mdv` and `ahb_spi_s_directed` are allowed to fail, and the debug unit leg (`debug_bring_up`) is commented out. The `tb_top_debug` and `tb_top_trace` targets do not build: their firmware no longer fits the ROM.

Formal checks exist on the `work/local-eda` branch, not on `dev`; they are the source of issue #31.
