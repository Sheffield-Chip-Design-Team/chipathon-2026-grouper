---
title: "Boot ROM loader"
---

`sw/boot/bootloader.c` is the program in the 1 KiB ROM (`sw/boot/boot.hex`, linked by `sw/boot/boot.ld`, started by
`sw/boot/start_rv32e.S`). It runs from reset, prints `hi`, then serves a byte protocol on the UART at the baud fixed at
build time (`build_bootloader.sh --baud`).

| Command | Then send | Effect |
| --- | --- | --- |
| `R` | address, count (32-bit words, MSB first) | replies with `count` words read from `address` upward |
| `W` | address, count, then `count` words | stores them from `address` upward |
| `B` | — | stores 1 to the bank-switch register `0x7fff_fffc` |
| `\n` | — | echoes `\n` |

Any other byte is ignored.

There are no checks and no timeouts. `R` and `W` take any address and any 32-bit count, so a host that stops part
way through, or a byte lost on the line, leaves the bootloader waiting for bytes that never come. `B` starts whatever
RAM holds. The ways out are `rst_n` or JTAG (`halt`, then set `pc`), which works while the bootloader waits.

The host writes the program into RAM through its `0x4000_0000` alias with `W` (the image is linked for address 0), optionally reads it back with `R`, then sends `B`.
The bank-switch store swaps ROM and RAM in the decode and resets the CPU once the bus is idle, so the CPU starts again
at address 0, now in the RAM image. See [cpu_ss](../blocks/cpu_ss/index.md) for the hardware side and
[the system page](../system/index.md#a-boot-end-to-end) for the whole sequence.

`hw/tb/top/test_soc.py` plays the host in simulation: it loads `sw/build/firmware.hex` this way in every firmware leg.

## Booting from the PSRAM

An image bigger than the 8 KiB RAM can run from the 8 MiB PSRAM behind the [QSPI](../blocks/qspi/index.md) window,
with the same ROM. `sw/scripts/build_fw.sh --link psram` links code and read-only data at the window
(`0x8002_0000`, `sw/boot/psram.ld`); `.data` is copied into RAM at start-up, and `.bss` and the stack stay in RAM. The
PSRAM is volatile and the ROM does not drive the QSPI, so the host prepares everything with `W`:

1. route pads 8–14 to the QSPI (CE#1 on pad 10 too, so the QSPI holds a NOR's chip select high), enable the SIO inputs and bypass their synchronisers (GPIO `ALTSEL`, `IE`,
   `SYNC_EN_N`);
2. `CTRL.QUAD_MODE` = 1 and `CMD` = Exit Quad Mode (`0xF5`), then `CTRL` = 0 and `CMD` = Enter Quad Mode (`0x35`),
   then `CTRL.QUAD_MODE` = 1 again, and `R` of `STATUS` to check `INIT_DONE`. The `0xF5` matters after a reset that
   did not power the PSRAM down: it is still in QPI, where the single-bit `0x35` would arrive as a 4-bit command. A
   PSRAM in SPI mode sees two clocks of the `0xF5` and ignores it;
3. the image into the window;
4. `lui t0, 0x80020; jr t0` at RAM word 0, which `psram.ld` leaves free;
5. `B`. The bank switch resets only the CPU, so the QSPI set-up survives it; the CPU starts at RAM 0 and jumps to
   `reset_vec` in the PSRAM.

`hw/tb/tb_utils/bootloader.py` (`psram_bringup()`, `jump_stub()`) holds the sequence for both hosts:
`sw/scripts/load_fw.py --psram` on a board, and the `psram_boot` target of `grouper_soc_directed` (CI leg
`sw_psram_boot`) in simulation, where `stdlib_mem` runs from the PSRAM model. Every instruction fetch is a QPI read
of about 44 cycles, fewer when sequential fetches stream, so code in the PSRAM runs several times slower than from RAM.

::: {.callout-warning}
`sw/boot/boot.hex` is a committed build output and can lag the source (issue #50). The ROM build defines
`ROM_INIT_CONST`, so the image is fixed at synthesis: rebuild it with `sw/scripts/build_bootloader.sh` before
hardening.
:::
