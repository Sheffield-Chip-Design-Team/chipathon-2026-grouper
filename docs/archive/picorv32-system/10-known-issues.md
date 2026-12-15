::: {.callout-warning}
Archived: this page describes the picorv32 build and is not in the Hazard3 build. See the [archive index](../index.md).
:::

# 10. Known issues and inconsistencies

GitHub issues as of 7 December 2026, each compared with the code on `dev`. "Still present" means the code the issue cites is unchanged; the formal checks and simulations were not re-run for this page.

## Open bugs

| Issue | Problem | Full | Lite |
| --- | --- | --- | --- |
| [#32](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/32) | Unmapped addresses get a one-cycle AHB error; AHB-Lite requires two | still present | still present |
| [#33](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/33) | GPIO and helper slaves execute `BUSY` transfers. Not reachable with this CPU | still present | still present |
| [#34](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/34) | Debug AHB accesses complete in the address phase; reads return ROM data | still present | no debug |
| [#35](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/35) | CPU and debug completions swap when transfers overlap | still present | no debug |
| [#36](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/36) | Executing from the AHB region breaks the protocol. Do not run code there | still present | still present |
| [#37](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/37) | `x16`–`x31` encodings are not trapped | CPU settings unchanged | same |
| [#38](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/38) | `GPIO_IE` and `ALTSEL` reset values disagree with the GPIO spec. RTL: `0x0007` / `0x000F` | still present | `0x0080` / `0x00F0`, also not in the spec |
| [#39](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/39) | A debug freeze during a CPU load loses the response | still present | no debug |
| [#40](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/40) | Reading the bank register under a debug lock can reset the CPU | still present | no debug |
| [#41](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/41) | A debug access error interrupts the CPU | still present | no debug |

[#31](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/31) tracks these together.

## Issues that look out of date

| Issue | What the code shows |
| --- | --- |
| [#21](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/21) SPI master accepts illegal modes | Fixed: the write is dropped, `CFG_ERR` is set and the bus returns an error |
| [#22](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/22) SPI master "not yet functional" | It is integrated. `hw/rtl/spi_m/spi_m_bugs.md` lists most items as fixed |
| [#17](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/17) CPU subsystem rework | Done: `rom_ss`, `ram_ss` and the bank switch are in place |
| [#5](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/5) Should the UART accept `BUSY`? | It acts only on `NONSEQ` and `SEQ` |
| [#1](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/1) CPU trial synthesis | Superseded by the full builds |

[#2](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/2), [#3](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/3) and [#6](https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper/issues/6) are documentation and planning tasks. #7 and #16 (UART) are closed.

## Found while writing these pages

These have no GitHub issue.

| Problem | Detail |
| --- | --- |
| `DEBUG_PERIPH` builds do not compile | `interconnect_ss.sv` decodes `32'hf8000_2000`, which has nine hex digits. It should be `32'hf000_2000`, as in `sw/src/debug/debug.h`. Fix not yet committed |
| Three peripheral interrupts unconnected | SPI master, SPI slave and QSPI `irq` outputs |
| Lite pad registers do nothing | PU, PD, CS and SL can be written and read back, but the pads are tied to 0 |
| Stale comment in `sw/src/config.h` | Says the SPI master and QSPI have no RTL |
| `CLAUDE.md` is out of date | Its address map, block tree and "Outstanding RAM work" describe `ahb_rom`/`ahb_ram` and a map starting at 0 with no bank switch |
