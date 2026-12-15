::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 5. Boot and software

## Boot

Out of reset the CPU runs the ROM bootloader (`sw/boot/bootloader.c`). It sets up the UART, prints `hi`, and takes one-byte commands. Addresses, lengths and data are 32-bit, most significant byte first; lengths count words.

| Command | Arguments | Action |
| --- | --- | --- |
| `W` | address, length, data | Write memory |
| `R` | address, length | Read memory back |
| `B` |  | Switch banks and boot from RAM |

To run a program: build it for RAM, write it to `0x4000_0000`, send `B`. The default baud is 19200 at 10 MHz.

## Building firmware

```bash
FW_TEST=fibonnaci ./sw/scripts/build_fw.sh --link ram --baud 19200
```

A RAM image shares 4 KiB between code, data, interrupt stack and main stack, which leaves about 1 KiB for a test's own code.
