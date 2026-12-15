::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 3. Memory map

There are two decoders. `cpu_ss` decodes `addr[31:29]`; only addresses from `0x8000_0000` reach the AHB bus, where `interconnect_ss` decodes them. `sw/src/config.h` mirrors both.

## CPU decode

| Address | Bank 0 (reset) | Bank 1 |
| --- | --- | --- |
| `0x0000_0000` – `0x3FFF_FFFF` | ROM | RAM |
| `0x4000_0000` – `0x5FFF_FFFF` | RAM | ROM |
| `0x6000_0000` – `0x7FFF_FFFF` | bank switch register | bank switch register |
| `0x8000_0000` and above | AHB | AHB |

ROM and RAM alias throughout their regions. RAM is 4 KiB. The ROM window is 1 KiB, but the ROM only holds the bootloader (the build rejects more than 320 bytes).

Writing `0x7FFF_FFFC` sets the bank from bit 0 and resets the CPU. Reads return the bank in bit 0.

## AHB peripherals

| Address | Size | Peripheral | Lite |
| --- | --- | --- | --- |
| `0x8000_3000` | 4 KiB | UART | yes |
| `0x8000_4000` | 4 KiB | GPIO | yes |
| `0x8000_5000` | 4 KiB | QSPI | no |
| `0x8000_6000` | 4 KiB | SPI master | yes |
| `0x8000_7000` | 4 KiB | SPI slave | no |
| `0x8001_0000` | 64 KiB | External window | no |

Any other AHB address returns an error, which raises the bus-error interrupt.

The external port has 8-bit address and data and no select signal, so only 256 bytes of its window could be reached. It is tied off at `grouper_soc_top`.

## Bus behaviour

`cpu_ss` is the only master and issues `IDLE` and `NONSEQ` transfers, without bursts. ROM, RAM and the bank register complete in one cycle.
