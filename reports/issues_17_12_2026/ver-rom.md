# Verification: RTL simulation booted a rebuilt boot ROM, not the image in the layout

Labels: bug

## Body

**Area:** top-level simulation (`hw/tb/top/grouper_soc_directed.core`). **Found:** verification review, 17 Dec 2026.

### What happened
Every top-level RTL leg rebuilt the bootloader from source before simulating. The ROM hardened into `final/` is the committed `sw/boot/boot.hex` (71 words, 19200 baud, md5 `5c4d4f24…`); the rebuild with the pinned GCC 14 is 72 words and is built at the simulation baud (625000). So no RTL test exercised the ROM contents that are on silicon.

## Closing comment

Fixed in 68b2e4a, with the mask-ROM check from `work/lec-check` merged in f8c9e19:
- The `default` target's new `publish_layout_rom` hook simulates the committed image unchanged, after `check_mask_rom.sh` confirms `boot.hex`/`boot.vmem`/`boot.meta.vh` match `sw/boot/mask_rom.sha256`; otherwise it stops with an error.
- `test_soc.py` talks to the ROM at its own 19200 baud and switches to the firmware's rate at the bank switch (`rom_baud.txt`, `set_uart_baud`).
- A separate `rebuilt_rom` target keeps the old behaviour, in its own work root, because the ROM size is fixed when the model is verilated.

Verification: `default` (layout ROM), `rebuilt_rom`, `hazard3` 3/3 and `bringup` 4/4 pass with `FW_TEST=hello_world`; `sw_spi_m` 9/9 on the layout ROM.
