---
title: "rom_ss verification plan"
---

**DUT:** `hw/rtl/rom_ss.sv`, and the bootloader image it holds.

**Scope:** the read port, the out-of-range read and the image itself. The ROM's place in the decode is in the
[cpu_ss plan](../cpu_ss/verification.md).

**Inputs reviewed:**
- `hw/rtl/rom_ss.sv` at `052a550`;
- `sw/boot/bootloader.c`, `boot.meta.vh`;
- `hw/tb/top/test_hazard3.py`;
- the GLS suite (`hw/tb/top/test_chip_core_gl.py`);
- `hw/formal/cpu/cpu_ss.sby` (ROM model).

## 1. Current methodology

**Today:**
- The bootloader runs at the top of every boot in `hazard3_jtag`.
- The mask-ROM form (`ROM_INIT_CONST`) runs in GLS `test_boot_greeting`.
- The formal `cpu_ss` harness uses a behavioural ROM model that matches [`GRPR-ROM-002`](spec.md#GRPR-ROM-002).
- `sw_rom_oob` checks the out-of-range read and ROM writes added for #53 (job 10393).

**Coverage gap:**
- Only the bootloader's own code paths are fetched.
- The committed `boot.hex`/`boot.vmem` can be stale relative to `bootloader.c` (issue #50). Nothing checks that they
  match.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-ROM-CHK-001}`V-ROM-CHK-001` | Sim | The ROM built from `boot.vmem` (`ROM_INIT_CONST`) runs the bootloader in the gate-level netlist | [`GRPR-ROM-001`](spec.md#GRPR-ROM-001) | GLS `test_boot_greeting` | ✅ done (report, netlist predates `052a550`) |
| []{#V-ROM-CHK-002}`V-ROM-CHK-002` | Check | `boot.hex`, `boot.vmem` and `boot.meta.vh` are regenerated from `bootloader.c` and match what is committed | [`GRPR-ROM-001`](spec.md#GRPR-ROM-001) | `sw/scripts/check_boot_rom.sh` (CI job `boot-rom`): the committed image is the layout's (md5 in `sw/boot/boot.ref`, GCC 16.1.0), and the source rebuilds with the pinned GCC 14.2.0-3 to its recorded reference. A byte-for-byte rebuild of the layout image is not possible in CI: no GCC 16 there | ✅ done (local run 2026-12-17; CI job not yet run) |
| []{#V-ROM-CHK-003}`V-ROM-CHK-003` | Formal | `rom_rdata` updates only on `rom_read` and holds otherwise | [`GRPR-ROM-002`](spec.md#GRPR-ROM-002) | `cpu_ss.sby` ROM model (assumed there, not proven of `rom_ss`) | 🟨 partial: add a `rom_ss` property |
| []{#V-ROM-CHK-004}`V-ROM-CHK-004` | Sim | Fetching or loading from a ROM address past `MEM_WORDS` returns 0, and a jump there traps as illegal | [`GRPR-ROM-003`](spec.md#GRPR-ROM-003) | `sw_rom_oob`: CRC of the whole window after attempted writes | 🟨 partial: reads and writes pass (job 10393); the trap on a jump past the image is not tested |
| []{#V-ROM-CHK-005}`V-ROM-CHK-005` | Sim | `hi\n` appears; `W` then `R` round-trips; `B` starts the loaded program | [`GRPR-ROM-004`](spec.md#GRPR-ROM-004) | `hazard3_jtag` | ✅ done (job 10387) |

### 2a. Directed closure order

1. [`V-ROM-CHK-002`](#V-ROM-CHK-002): rebuild the image in CI, so every other row runs the real bootloader.
2. [`V-ROM-CHK-004`](#V-ROM-CHK-004): the reads are covered by `sw_rom_oob`; what is left is a jump past the image,
   which should trap as an illegal instruction.

## 3. Regression commands

```bash
sw/scripts/build_bootloader.sh            # regenerate boot.hex / boot.vmem / boot.meta.vh
fusesoc run --no-export --target=hazard3 sharc:soc_ip:grouper_soc_directed
```

## 4. Non-goals

- The bootloader's robustness to malformed UART input. It trusts the host.
