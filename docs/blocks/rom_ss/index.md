---
title: "rom_ss: boot ROM"
---

`hw/rtl/rom_ss.sv` is the boot ROM: a synchronous read-only memory holding the UART bootloader
(`sw/boot/bootloader.c`). [Specification](spec.md) · [Verification plan](verification.md)

## How it works

`cpu_ss` drives `rom_read` and `rom_addr` (`HADDR[9:2]`) in a ROM read's address phase. `rom_ss` registers the
addressed word into `rom_rdata` on the next clock edge, and `cpu_ss` returns it in the data phase. There is no wait
state. `rom_rdata` holds between reads.

The array has `MEM_WORDS` entries, the size of the bootloader image (72 words today), set by `sw/boot/boot.meta.vh`.
`rom_addr` can index 256 words, so a read past the image returns 0, which is an illegal instruction: a stray jump
into the empty part of the ROM traps instead of executing aliased code (issue #53).

```{mermaid}
flowchart LR
  B[sw/boot/bootloader.c] -->|build_bootloader.sh --baud N| V[boot.vmem / boot.hex<br/>boot.meta.vh: MEM_WORDS]
  V -->|ROM_INIT_CONST: one assign per word| S[synthesis: mask ROM in std cells]
  V -->|$readmemh boot.hex| M[simulation]
```

In synthesis (`ROM_INIT_CONST`) each word is a constant assignment, so the ROM becomes standard-cell logic. In
simulation the array is loaded with `$readmemh("boot.hex")`. Both files are generated: rebuild them with
`sw/scripts/build_bootloader.sh` whenever the bootloader changes. The committed copies are stale today (issue #50).

## The bootloader

After reset the bootloader sets up the UART, prints `hi\n`, and serves three commands. All numbers are 32-bit and
big-endian:

| Command | Bytes that follow | Action |
| --- | --- | --- |
| `W` | *addr*, *len*, then *len* words | store the words from *addr* upwards |
| `R` | *addr*, *len* | send *len* words back, from *addr* upwards |
| `B` | — | store 1 to `0x7fff_fffc`: swap ROM and RAM and restart the CPU from RAM |

Programs are loaded to `RAM_BASE` = `0x4000_0000`, which becomes `0x0000_0000` after `B`.
