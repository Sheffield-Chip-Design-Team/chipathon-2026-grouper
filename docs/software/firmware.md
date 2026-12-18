---
title: "Firmware: drivers, interrupts and tests"
---

Firmware runs in machine mode on Hazard3 (RV32EMC, `-march=rv32emc -mabi=ilp32e`). Application images are linked at
address 0 by `sw/boot/ram.ld` (8 KiB, code, data and stack together), written through the RAM alias at `0x4000_0000`
by the [boot ROM](bootloader.md), and run from 0 after the bank switch.
An image too big for RAM can instead be linked for the PSRAM with `build_fw.sh --link psram` (`sw/boot/psram.ld`)
and booted from it ([Booting from the PSRAM](bootloader.md#booting-from-the-psram)).

## Start-up

`sw/src/start_irq_rv32e.S`:

1. sets `gp` and `sp`;
2. points `mtvec` at `irq_vec` (direct mode);
3. clears `mcountinhibit` (Hazard3 resets with the counters stopped);
4. enables external interrupts in `mie` and `mstatus`, with every source still masked;
5. jumps to `ResetHandler`, which calls `main`.

## Drivers

| Header | Calls |
| --- | --- |
| `drivers/uart/uart.h` | `init_uart()`, `uart_tx(c)`, `uart_rx()`, `uart_blocking_rx()`, `uart_status()` |
| `drivers/gpio/gpio.h` | register offsets and bit names for pad direction, pulls and `ALTSEL` |
| `drivers/spi_m/spi_m.c`, `drivers/qspi/qspi.c` | transaction helpers used by `test_spi_m.c` and `test_qspi.c` |
| `irq/irq.h` | `set_irq_mask(mask)` and the weak `uart_rx_handler(c)` |

## Interrupts

The two UART lines are Hazard3 external interrupts 0 and 1. `set_irq_mask()` keeps the picorv32-era mask convention
(a set bit masks): `IRQ_UART_RX` (`0x8`) is `irq[0]` and `IRQ_UART_RX_ERR` (`0x10`) is `irq[1]`. It writes the
Xh3irq `meiea` enables and returns the previous mask. `irq_vec_rv32e.S` saves the caller-saved registers on the
current stack and calls `irq()`, which pops the RX FIFO into `uart_rx_handler()`.

```c
set_irq_mask(0xfffffff8 & ~IRQ_UART_RX);   // unmask RX only
```

## Tests

Each `sw/tests/test_<name>.c` is a top-level firmware test, run by `FW_TEST=<name>` and by a `sw_<name>` CI leg. The
whole image, stack included, must fit the RAM, which leaves room for about a dozen `G_CHECK`s per test.
