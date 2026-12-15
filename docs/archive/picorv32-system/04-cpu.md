::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 4. CPU subsystem

`hw/rtl/cpu_ss.sv`

## Configuration

| `picorv32` parameter | Value |
| --- | --- |
| `ENABLE_REGS_16_31` | 0 (RV32E) |
| `ENABLE_REGS_DUALPORT` | 0 |
| `COMPRESSED_ISA`, `ENABLE_MUL`, `ENABLE_DIV` | 1 |
| `BARREL_SHIFTER` | 0 |
| `ENABLE_IRQ`, `ENABLE_IRQ_QREGS`, `ENABLE_IRQ_TIMER` | 1 |
| `CATCH_MISALIGN`, `CATCH_ILLINSN` | 1 |
| `PROGADDR_RESET` / `PROGADDR_IRQ` | `0x00` / `0x10` |

Build firmware with `-march=rv32emc -mabi=ilp32e`.

## Interrupts

| Bit | Source |
| --- | --- |
| 0 | CPU timer |
| 1 | `EBREAK`, `ECALL`, illegal instruction |
| 2 | Bus error (AHB error response, misaligned access) |
| 3 | UART receive |
| 4 | UART receive error |

The SPI master, SPI slave and QSPI have interrupt registers, but **their interrupt outputs are not connected**. Poll them.

## Debug unit

`hw/rtl/debug/dbg_ctrl.sv`, reached through the SPI slave. It can lock the bus, read and write memory, and freeze, step or reset the CPU. It is not in the Lite build. See the [open `cpu_ss` bugs](10-known-issues.md) before relying on it.
