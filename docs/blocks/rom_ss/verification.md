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
- Nothing tests the out-of-range read added for #53.

**Coverage gap:**
- Only the bootloader's own code paths are fetched.
- The committed `boot.hex`/`boot.vmem` can be stale relative to `bootloader.c` (issue #50). Nothing checks that they
  match.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-ROM-CHK-001}`V-ROM-CHK-001` | Sim | The ROM built from `boot.vmem` (`ROM_INIT_CONST`) runs the bootloader in the gate-level netlist | [`GRPR-ROM-001`](spec.md#GRPR-ROM-001) | GLS `test_boot_greeting` | ✅ done (report, netlist predates `052a550`) |
| []{#V-ROM-CHK-002}`V-ROM-CHK-002` | Check | `boot.hex`, `boot.vmem` and `boot.meta.vh` are regenerated from `bootloader.c` and match what is committed | [`GRPR-ROM-001`](spec.md#GRPR-ROM-001) | new CI step running `build_bootloader.sh` and `git diff --exit-code` | ⬜ planned (#50) |
| []{#V-ROM-CHK-003}`V-ROM-CHK-003` | Formal | `rom_rdata` updates only on `rom_read` and holds otherwise | [`GRPR-ROM-002`](spec.md#GRPR-ROM-002) | `cpu_ss.sby` ROM model (assumed there, not proven of `rom_ss`) | 🟨 partial: add a `rom_ss` property |
| []{#V-ROM-CHK-004}`V-ROM-CHK-004` | Sim | Fetching or loading from a ROM address past `MEM_WORDS` returns 0, and a jump there traps as illegal | [`GRPR-ROM-003`](spec.md#GRPR-ROM-003) | new firmware test | ⬜ planned |
| []{#V-ROM-CHK-005}`V-ROM-CHK-005` | Sim | `hi\n` appears; `W` then `R` round-trips; `B` starts the loaded program | [`GRPR-ROM-004`](spec.md#GRPR-ROM-004) | `hazard3_jtag` | ✅ done (job 10387) |

### 2a. Directed closure order

1. [`V-ROM-CHK-002`](#V-ROM-CHK-002): rebuild the image in CI, so every other row runs the real bootloader.
2. [`V-ROM-CHK-004`](#V-ROM-CHK-004): firmware that loads from `0x0000_0000 + 4*MEM_WORDS` and `0x0000_03fc` before the bank switch
   (from a RAM-resident test, read `0x4000_0000 + …` after it).

## 3. Regression commands

```bash
sw/scripts/build_bootloader.sh            # regenerate boot.hex / boot.vmem / boot.meta.vh
fusesoc run --no-export --target=hazard3 sharc:soc_ip:grouper_soc_directed
```

## 4. Non-goals

- The bootloader's robustness to malformed UART input. It trusts the host.
