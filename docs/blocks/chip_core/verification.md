---
title: "chip_core verification plan"
---

**DUT:** `hw/pd/grouper_soc_chip_core.sv` and the signed-off macro.

**Scope:**
- the pad map and the fixed controls;
- the slot-level sign-off.

The SoC behaviour behind the pads is covered in the [SoC plan](../../system/verification.md).

**Inputs reviewed:**
- `grouper_soc_chip_core.sv` at `052a550`;
- `info.yaml`;
- `hw/tb/top/test_chip_core_gl.py`;
- the 2026-12-15 report.

## 1. Current methodology

**Today:**
- GLS checks every pad control after reset on the signed-off netlist.
- LVS checks the netlist against the layout.
- The pin template is identical to the organisers' ACE DEF (240/240 pins, same layers and positions).

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-CHIP-CHK-001}`V-CHIP-CHK-001` | Check | The macro's pins match the organisers' 30-pad DEF one for one | [`GRPR-CHIP-001`](spec.md#GRPR-CHIP-001) | the organisers' `project-def-A12/ACE` DEF compared with the placeholder | ✅ done: identical (`reports/tapeout_readiness_15_12_2026.md`, B2) |
| []{#V-CHIP-CHK-002}`V-CHIP-CHK-002` | Sim | Each GPIO pad follows its own register bit: drive, read back and alternate function per pad | [`GRPR-CHIP-002`](spec.md#GRPR-CHIP-002) | `sw_gpio_regs`, `sw_gpio_echo` (RTL); `sw_spi_m`, `sw_qspi` for the alternate pads | ✅ done (job 10387) |
| []{#V-CHIP-CHK-003}`V-CHIP-CHK-003` | Sim | Every fixed pad control has its constant value after reset, in the netlist | [`GRPR-CHIP-003`](spec.md#GRPR-CHIP-003) | GLS `test_reset_pad_controls` | ✅ done (report) |

## 3. Regression commands

```bash
FW_TEST=gpio_echo fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
python3 hw/tb/top/run_chip_core_gl.py
```
