---
title: "Verification strategy"
---

Every requirement in a block or system specification is closed by one or more verification items in that block's
plan. The [traceability matrix](traceability.md) lists them all. `docs/tools/trace.py` keeps the links in both
directions: it rewrites each spec's **Verified by** column from the plans and fails on a dangling ID, a duplicate, or
a requirement with neither an item nor a written waiver.

## Four kinds of evidence

| Kind | Where | What it proves | Runs |
| --- | --- | --- | --- |
| Block simulation | `hw/tb/<block>/` (cocotb + Verilator), `hw/dv/` (pyuvm) | register behaviour, wire protocol and AHB responses, cycle by cycle | CI matrix, `make test-block BLOCK=…` |
| SoC firmware | `sw/tests/test_*.c` on `grouper_soc_directed`, with `hw/tb/top/test_soc.py` as the host, pads and device models | the integrated chip: boot over UART, bank switch, pad routing, interrupts, JTAG | CI matrix, `FW_TEST=…` |
| Formal | `hw/formal/` on `work/hz-formal` (SymbiYosys) | AHB-Lite compliance of the fabric and every subordinate for any legal manager; reset behaviour; riscv-formal on Hazard3 | by hand; report `reports/hz_verification_15_12_2026.md` |
| Gate level | `hw/pd/gl/gls_job.sh`, `boot_gl_job.sh` (Icarus + SDF) | the hardened netlist boots and runs, with the SRAM models, in 0, 1 and random initial states | by hand on the cluster |

Analysis items (`ANALYSIS`) cover structural properties that a simulation cannot prove: a single clock domain, the
reset style, synchroniser placement. They cite the RTL inspection or the lint and STA runs that support them.

## Status labels

| Label | Meaning |
| --- | --- |
| ✅ done | a named test or proof checks the stated pass criterion and has a passing run (job number given) |
| 🟨 partial | evidence exists but does not close the item, or it needs a rerun on the current RTL |
| ⬜ planned | no adequate test yet |
| ANALYSIS | closed by inspection or by a tool report, not by a test |

A CI leg marked `fail_ok` is not passing evidence.

## CI matrix

`.github/sim-ci-targets.yaml` is the authoritative list. On the cluster, `hw/tb/run_matrix_job.sh` runs it (or a
subset, `LEGS=…`) as one job.

| Group | Legs |
| --- | --- |
| lint | `grouper_soc_lint`, `ahb_uart_lint`, `ahb_gpio_ctrl_lint`, `ahb_qspi_lint`, `ahb_spi_m_lint`, `ahb_spi_s_lint`, `ahb_spi_s_regs_lint` |
| block | `ahb_uart_directed`, `ahb_gpio_ctrl_directed`, `ahb_qspi_directed`, `ahb_spi_m_directed`, `ahb_spi_s_regs_directed`, `ahb_uart_mdv` (no leg may fail) |
| SoC | `grouper_soc_tb_top`, `hazard3_jtag`, and the firmware legs `sw_fibonnaci`, `sw_uart_echo`, `sw_uart_irq`, `sw_irq_sources`, `sw_spi_s_loop`, `sw_gpio_regs`, `sw_gpio_echo`, `sw_spi_m`, `sw_qspi`, `sw_reset_inflight`, `sw_rom_oob`, `sw_stdlib_*` |
| lite | `lite_sw_uart_echo`, `lite_sw_gpio_regs`, `lite_sw_gpio_echo`, `lite_sw_spi_m` (the `GROUPER_LITE` build) |
| archive | `ahb_spi_s_directed`, `ahb_spi_s_debug_port`: the FIFO SPI slave, not in the Hazard3 SoC |

The last full run is job 10393 on `2b1fee7`: 31 of 33 legs passed. The other two, `ahb_qspi_directed` and
`grouper_soc_tb_top`, did not build for lack of `lz4.h` on the cluster, as in job 10387; both passed with VCD tracing
in job 10388. The formal tasks were last run in job 10391 on `work/hz-formal` (`28dc2f7`), and all 15 passed.

## Plans

- [System](../system/verification.md)
- Blocks: [cpu_ss](../blocks/cpu_ss/verification.md) · [rom_ss](../blocks/rom_ss/verification.md) ·
  [ram_ss](../blocks/ram_ss/verification.md) · [interconnect](../blocks/interconnect/verification.md) ·
  [UART](../blocks/uart/verification.md) · [GPIO](../blocks/gpio/verification.md) ·
  [SPI master](../blocks/spi_m/verification.md) · [SPI slave](../blocks/spi_s/verification.md) · [QSPI](../blocks/qspi/verification.md) ·
  [reset and clock](../blocks/reset_clock/verification.md) · [chip core](../blocks/chip_core/verification.md)
