::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](index.md).
:::

# Area reduction: RTL changes needing extra verification

Branch `area-reduction-plan`, started 2026-11-03. Every item below is an RTL edit made to
shrink area. **None has been simulated yet**; they were written on a machine without a
simulator. Each needs the listed checks before PnR results from them are trusted.

| # | Change | File | Risk | Required verification |
| --- | --- | --- | --- | --- |
| 1 | `ENABLE_REGS_DUALPORT` 1 -> 0 | `hw/rtl/cpu_ss.sv` | Two-register instructions take an extra cycle. Any timing-sensitive firmware (UART baud loops, SPI bit-bang, busy-wait delays) shifts. IRQ latency changes. | `grouper_soc_directed` with `FW_TEST` = `uart_echo`, `gpio_regs`, `spi_m`, `qspi`, `stdlib_*`, `debug_heartbeat`. Check cycle-count-sensitive tests and the `sw_spi_m` CI leg against the APS6404L model. |
| 2 | `small_sync_fifo`: `memory` has no reset; `rdata` loads only on `read && !empty` | `hw/rtl/common/small_sync_fifo.sv` | Behaviour change: `read` on an empty FIFO used to load `memory[rptr]` into `rdata`, now holds `rdata`. Used by 6 FIFOs (uart tx/rx, spi_s tx/rx, spi_m tx/rx). Uninitialised storage is X in Icarus/GL sim, so any read-before-write shows up there, not in Verilator. | `block-regression` uart, spi_s, spi_m. Add a directed case: read empty FIFO after reset and after `flush` (expect 0); write-then-flush-then-read. Run one GL/Icarus pass to catch X propagation. |
| 3 | `spi_m_tx.addr_shift` reset-less, split into own `always_ff` | `hw/rtl/spi_m/spi_m_tx.sv` | Load/shift enables were hand-split from the reset block; a mismatch silently corrupts the address. Only read in `ST_ADDR`. | spi_m block TB with all four `addr_bytes` values; `sw_spi_m` leg. Baseline is 18/21 (`SPIM-ISSUE-027`): confirm the same 3 fail and no new ones. |
| 4 | `spi_s_core.address_shift` reset-less, split into own `always_ff` | `hw/rtl/spi_s/spi_s_core.sv` | Enable is `!flush && !spi_s_ss && sample_edge && state in {ADDRESS, ADDR32}`. Must equal the original else-if chain. Stale contents across aborted frames. | `ahb_spi_s_directed` (currently `fail_ok`, so read results by hand, not by CI colour). Add: abort mid-address with `ss` high, then a full frame; 24-bit and 32-bit address phases; debug bus ops. |

## Not yet changed, needs analysis first

- `dbg_ctrl` request/response registers (`req_addr_r`, `req_wdata_r`, `rsp_rdata_r`,
  about 96 flops) and `bus_addr_r`/`bus_wdata_r`, which drive `dbg_addr`/`dbg_wdata`.
  Candidates only if nothing combinational reads them before first load and
  `dbg_rsp_rdata` is only sampled with `rsp_valid`. `busaddr_r`/`busdata_r` are
  debugger-visible: keep reset.
- qspi `write_data_latched`, `rx_shift`, `data_reg`; spi_s `rx`/`tx` shifts; uart rx data.

## Known failures that predate this work

`gpio_regs` fails 13/14 on the ALTSEL reset value; `tb_top` default firmware overflows the
ROM by 1428 B; `spi_m` block TB fails 3/21. Do not attribute these to the area changes.

## PnR-side follow-ups

- The reset-controller baseline (CLAUDE.md step 1) has still not been run.
- STA runs two corners; `max_ss_125C_3v00` is commented out in `config.yaml`, so setup
  results are weaker evidence than they look.
- LVS, not route DRC, catches shorts. Do not accept a DRC-clean GDS without LVS passing.
