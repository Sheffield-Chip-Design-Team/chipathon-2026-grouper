---
title: "Known issues"
---

Status on `hz/ace-8k` at `052a550` (15 December 2026). Issue numbers refer to the GitHub tracker. Fixes are committed
locally and not yet pushed.

## Fixed on this branch

| Issue | Block | Summary | Fix and evidence |
| --- | --- | --- | --- |
| #44 | cpu_ss | A CPU-only reset (bank switch, `ndmreset`, hart reset) cut off a peripheral transfer in its data phase. A SPI word store right before the bank switch reached the device as four zero bytes. | `052a550`: the reset waits for the bus to go idle ([`GRPR-CPUSS-011`](../blocks/cpu_ss/spec.md#GRPR-CPUSS-011)). `sw_reset_inflight` fails on the old RTL (job 10386) and passes (job 10387). [Waveforms](../blocks/cpu_ss/index.md#reset-waits-for-the-bus) |
| #45 | spi_m | A word store into a full TX FIFO was held, not dropped, and stalled later transfers, IDLE included. | `052a550`: lanes are pushed inside the store's own data phase; a full FIFO drops the rest and sets `OVERFLOW` ([`GRPR-SPIM-024`](../blocks/spi_m/spec.md#GRPR-SPIM-024), [`GRPR-SPIM-025`](../blocks/spi_m/spec.md#GRPR-SPIM-025)). `test_word_push_meets_full_fifo`, job 10387. |
| #53 | rom_ss | With `MEM_WORDS` not a power of two, a ROM read past the image indexed beyond the array. | `052a550`: an index ≥ `MEM_WORDS` returns 0 ([`GRPR-ROM-003`](../blocks/rom_ss/spec.md#GRPR-ROM-003)). |
| #38 | gpio | `GPIO_IE` reset to `0x0007` against a spec of 0. | Every GPIO register resets to 0 on this branch ([`GRPR-GPIO-018`](../blocks/gpio/spec.md#GRPR-GPIO-018)). |

## Open

| Issue | Area | Summary | Needed |
| --- | --- | --- | --- |
| #48 | pads | The ACE pin template is a placeholder. | Replace it with the organisers' 30-pad DEF before submission. |
| #49 | sign-off | Max slew and max cap (13 and 153 violations at max_ss) are counted against LibreLane's 3 ns and 0.2 pF defaults. | Decide the limits to sign off against. |
| #46 | PnR | `ROUTING_OBSTRUCTIONS` misses the VSS Metal2 strap at x 651.56–656.60 µm. | Add the third strap to every `config_ace_hz*` variant. |
| #47 | PnR | `signoff_eco.sh` resumes at `OpenROAD.RCX` and copies antenna and route-DRC metrics forward instead of re-measuring them. | Re-run those checks on the ECO layout. |
| #51 | PnR | `LIB` paths hard-code `/foss/pdks`. | Use `pdk_dir::`. |
| #50 | software | The committed `sw/boot/boot.hex` predates the 8 KiB RAM (stack at the top of the old 4 KiB). With `ROM_INIT_CONST` this image is what gets hardened. | Rebuild and commit the boot images before the next hardening run. |
| #52 | software | `sw/src/config.h` still defines `AHB_SPI_S_BASE`; that window is unmapped and answers ERROR. | Remove the define. |

## Verification owed

- **Formal rerun.** The `cpu full`, `no_dm_reset`, `soc soc` and `soc bmc` tasks failed on `033a309` because of #44
  and #45. They need rerunning on `052a550` (`work/hz-formal`).
- **GLS.** The gate-level legs passed on the pre-fix netlist. A new netlist with the fixes needs synthesis, PnR and a
  GLS rerun, including the bank-switch UART check (fix `91e11ab`).
- **[`GRPR-SPIM-011`](../blocks/spi_m/spec.md#GRPR-SPIM-011).** The spec asked for a configurable shift width; the RTL fixes it at 8 bits. Retired pending
  confirmation from the block owner.
- **[`GRPR-QSPI-023`](../blocks/qspi/spec.md#GRPR-QSPI-023).** A reduced start-up SCK was asked for; `CLKDIV` resets to 5 MHz. Retired pending confirmation.
- **Tooling.** The header comment of `hw/tb/run_matrix_job.sh` still describes `sw_reset_inflight` as an extra leg
  not in the CI YAML. It is in the YAML now.
- **Block-bench FST.** The cluster image has no `lz4.h`, so `ahb_qspi_directed` and `grouper_soc_tb_top` fail to
  build with FST tracing. Run them with VCD (job 10388).

## Not applicable to Hazard3

Issues #37 and #39–#41 concern picorv32 and its debug unit, neither of which is in this build. They remain open for
the `dev` branch. See the [archive](../archive/index.md).
