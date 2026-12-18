---
title: "Clocks and resets verification plan"
---

**DUT:** `reset_controller`, `clk_gate`, `gf180mcu_rst_buf_wrapper` and the GPIO synchronisers in `grouper_soc_top`.

**Scope:** reset sequencing, the clock gate, the reset root and input synchronisation. The CPU-only reset is in the
[cpu_ss plan](../cpu_ss/verification.md).

**Inputs reviewed:**
- the RTL at `052a550`;
- `librelane/classic/grouper_chip_core.sdc`;
- the GLS suite;
- the sign-off results in the 2026-12-15 report.

## 1. Current methodology

**Today:**
- Every simulation passes through the reset sequence. GLS `test_reset_pad_controls` runs it on the netlist under 0, 1
  and random flop initialisation.
- Sign-off STA closes reset recovery and removal through the root buffer.
- No test checks the state sequence's timing, and none drives the GPIO synchroniser bypass.

**Coverage gap:** none of the following has been exercised: reset reasserted during the sequence, a short reset
pulse, or the bypass.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-CRG-CHK-001}`V-CRG-CHK-001` | Sim | The netlist comes out of reset to a defined state with flops initialised 0, 1 or random | [`GRPR-CRG-001`](spec.md#GRPR-CRG-001), [`GRPR-CRG-002`](spec.md#GRPR-CRG-002) | GLS `test_reset_pad_controls` | ✅ done (report) |
| []{#V-CRG-CHK-002}`V-CRG-CHK-002` | Sim | The state sequence and its 8-clock spacing; `clk_soc` stops during release; reset reasserted mid-sequence restarts it | [`GRPR-CRG-002`](spec.md#GRPR-CRG-002) | `hw/tb/reset_clock/test_reset_controller.py` (`reset_controller_directed`): run lengths 8/7/9 (the clock-gate latch adds one), `rst_request`, restart mid-sequence, glitch monitor; a clock-during-release mutant fails | ✅ done (local run 2026-12-17) |
| []{#V-CRG-CHK-003}`V-CRG-CHK-003` | STA | The gated clock is one CTS-built net through `icgtp_4`, and clock-gating checks pass in all corners | [`GRPR-CRG-003`](spec.md#GRPR-CRG-003) | sign-off `ace_hz_int_signoff` | ✅ done (report) |
| []{#V-CRG-CHK-004}`V-CRG-CHK-004` | STA | STA finds the root buffer pin (no "reset root buffer … not found" warning) and reset recovery/removal meet in all corners | [`GRPR-CRG-004`](spec.md#GRPR-CRG-004) | sign-off `sta.log` | 🟨 partial: timing met; confirm the warning is absent in `ace_hz_int_signoff` |
| []{#V-CRG-CHK-005}`V-CRG-CHK-005` | Sim | A GPIO input reaches `GPIO_IN` two clocks after a pad change when synchronised, and in the same cycle when bypassed | [`GRPR-CRG-005`](spec.md#GRPR-CRG-005) | `drive_gpio_sync()` (`sw_gpio_sync`), as [`V-GPIO-CHK-001`](../gpio/verification.md#V-GPIO-CHK-001) | ✅ done (local run 2026-12-17) |

## 3. Regression commands

```bash
python3 hw/tb/top/run_chip_core_gl.py
grep -n "reset root buffer" librelane/classic/runs/<run>/**/sta*.log
```

## 4. Non-goals

- Metastability of a bypassed GPIO input. By construction, nothing is guaranteed there.
