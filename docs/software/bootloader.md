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

The host writes the program into RAM through its `0x4000_0000` alias with `W` (the image is linked for address 0), optionally reads it back with `R`, then sends `B`.
The bank-switch store swaps ROM and RAM in the decode and resets the CPU once the bus is idle, so the CPU starts again
at address 0, now in the RAM image. See [cpu_ss](../blocks/cpu_ss/index.md) for the hardware side and
[the system page](../system/index.md#a-boot-end-to-end) for the whole sequence.

`hw/tb/top/test_soc.py` plays the host in simulation: it loads `sw/build/firmware.hex` this way in every firmware leg.

::: {.callout-warning}
`sw/boot/boot.hex` is a committed build output and can lag the source (issue #50). The ROM build defines
`ROM_INIT_CONST`, so the image is fixed at synthesis: rebuild it with `sw/scripts/build_bootloader.sh` before
hardening.
:::
