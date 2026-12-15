---
title: "rom_ss specification"
---

Block requirements for `hw/rtl/rom_ss.sv`. See [how it works](index.md).

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-ROM-001}`GRPR-ROM-001` | The ROM shall hold the bootloader image built by `sw/scripts/build_bootloader.sh`: `MEM_WORDS` 32-bit words from `boot.vmem` in synthesis (`ROM_INIT_CONST`) and from `boot.hex` in simulation. The image shall fit in 2^`ADDR_WIDTH` = 256 words. | [`V-ROM-CHK-001`](verification.md#V-ROM-CHK-001), [`V-ROM-CHK-002`](verification.md#V-ROM-CHK-002) |
| []{#GRPR-ROM-002}`GRPR-ROM-002` | On a clock edge with `rom_read` set, `rom_rdata` shall take the word at `rom_addr`; without `rom_read` it shall hold. | [`V-ROM-CHK-003`](verification.md#V-ROM-CHK-003) |
| []{#GRPR-ROM-003}`GRPR-ROM-003` | A read with `rom_addr` ≥ `MEM_WORDS` shall return 0. (Issue #53.) | [`V-ROM-CHK-004`](verification.md#V-ROM-CHK-004) |
| []{#GRPR-ROM-004}`GRPR-ROM-004` | The bootloader shall print `hi\n` at the baud it was built for, then serve `W`, `R` and `B` as described in [the bootloader](index.md#the-bootloader). | [`V-ROM-CHK-005`](verification.md#V-ROM-CHK-005) |
