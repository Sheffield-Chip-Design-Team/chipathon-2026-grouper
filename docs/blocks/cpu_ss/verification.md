---
title: "cpu_ss verification plan"
---

**DUT:** `hw/rtl/cpu_ss.sv`, with `hazard3_cpu_1port`, `hazard3_dm` and `hazard3_jtag_dtm` from `ip/hazard3`.

**Scope:**
- the decode into ROM, RAM, bank switch and peripheral port;
- ROM and RAM interface timing, including the write-then-read replay;
- the bank-switch register;
- the CPU-only reset gate;
- the debug transport and module integration;
- the IRQ inputs.

The Hazard3 core's ISA behaviour is covered by riscv-formal (rows 1–2), not by this plan's own tests.

**Inputs reviewed:**
- `hw/rtl/cpu_ss.sv` at `052a550`;
- [cpu_ss specification](spec.md);
- `hw/formal/cpu/` and `hw/formal/cpu/hazard3/` on `work/hz-formal`;
- `reports/hz_verification_15_12_2026.md` (formal run on `033a309`, before `052a550`);
- `hw/tb/top/test_soc.py`, `test_hazard3.py`, `sw/tests/test_reset_inflight.c`, `test_uart_irq.c`;
- `.github/sim-ci-targets.yaml`; regression jobs 10386, 10387 and 10388.

## 1. Current methodology

**Today:**
- **Formal** carries most of the block-level evidence. `hw/formal/cpu/cpu_ss.sby` replaces Hazard3, the DM and the DTM
  with free stand-ins. It then proves `cpu_ss`'s responses to any legal CPU, its manager behaviour on the peripheral
  port, end-to-end ROM/RAM data, and the bank-switch register against a reference.
  - These are bounded checks (BMC depth 20), not proofs.
  - Tasks `full` and `no_dm_reset` failed on issue #44 before the fix. They have not been rerun on `052a550`.
- **SoC simulation** covers the integrated behaviour:
  - every firmware leg boots through the bank switch;
  - `sw_reset_inflight` covers the reset gate;
  - `hazard3_jtag` covers the debug path;
  - `sw_uart_irq` covers the IRQ inputs.
- **riscv-formal** covers the core in the Grouper configuration.
- **Coverage gap:** there is no code or functional coverage on `cpu_ss`. The reset gate is directed-tested at one
  timing point only (the SPI store directly after the bank-switch store).

The active order is:

1. Rerun `make formal-all` (cpu tasks) on `052a550`. `full` and `no_dm_reset` should now pass without the
   `FV_NO_BS_INFLIGHT` assumption.
2. Add a cover for each reset source arriving during a peripheral wait state, during a RAM replay and with the bus
   idle.
3. Add the planned debug-reset tests (rows 14–15).

### 1a. Coverage model

- reset source (bank switch, `ndmreset`, hart reset) × bus state when it arrives (idle; peripheral data phase with 0, 1
  or 3 wait states; ERROR first cycle; RAM replay; ROM or RAM data phase);
- the decode region of the transfer in flight, and of the next one held;
- RAM write followed by RAM read: same word, different word, different bank;
- `HSIZE` × `HADDR[1:0]` for RAM writes.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-CPUSS-CHK-001}`V-CPUSS-CHK-001` | Formal | 70 instruction checks plus `reg`, `pc_fwd`, `pc_bwd`, `unique`, `causal` and the bus checks, on Hazard3 configured as `cpu_ss` builds it | [`GRPR-CPUSS-001`](spec.md#GRPR-CPUSS-001) | riscv-formal `checks.cfg` | ✅ done (report, 2026-12-15) |
| []{#V-CPUSS-CHK-002}`V-CPUSS-CHK-002` | Formal | An instruction naming `x16`–`x31` traps | [`GRPR-CPUSS-002`](spec.md#GRPR-CPUSS-002) | riscv-formal `checks_etrap.cfg` | ✅ done (report) |
| []{#V-CPUSS-CHK-003}`V-CPUSS-CHK-003` | Formal | Each transfer reaches the destination the decode names; the bank-switch decode is not wider than `011` | [`GRPR-CPUSS-003`](spec.md#GRPR-CPUSS-003) | `cpu_ss.sby` reference models; "bank switch decoded too wide" mutant caught | ✅ done (bounded) |
| []{#V-CPUSS-CHK-004}`V-CPUSS-CHK-004` | Formal | ROM reads return the tracked ROM word with no wait state; a ROM write changes nothing | [`GRPR-CPUSS-004`](spec.md#GRPR-CPUSS-004), [`GRPR-CPUSS-007`](spec.md#GRPR-CPUSS-007) | `cpu_ss.sby` ROM model | ✅ done (bounded) |
| []{#V-CPUSS-CHK-005}`V-CPUSS-CHK-005` | Formal | RAM reads return what the RAM holds; RAM writes store exactly the strobed bytes | [`GRPR-CPUSS-005`](spec.md#GRPR-CPUSS-005) | `cpu_ss.sby` RAM model | ✅ done (bounded) |
| []{#V-CPUSS-CHK-006}`V-CPUSS-CHK-006` | Formal | A read after a write waits exactly one cycle and returns the new data; removing the wait is caught | [`GRPR-CPUSS-006`](spec.md#GRPR-CPUSS-006) | `cpu_ss.sby`; "RAM collide wait removed" mutant | ✅ done (bounded) |
| []{#V-CPUSS-CHK-007}`V-CPUSS-CHK-007` | Formal | The response to the CPU obeys AHB-Lite (ERRS) and ERROR comes only from the peripheral port | [`GRPR-CPUSS-007`](spec.md#GRPR-CPUSS-007) | `cpu_ss.sby` `no_reset` | ✅ done (bounded) |
| []{#V-CPUSS-CHK-008}`V-CPUSS-CHK-008` | Formal | The peripheral port obeys AHB-Lite as a manager (ERRM), including `HTRANS` IDLE while a replay is in progress; removing the `HTRANS` gate is caught | [`GRPR-CPUSS-008`](spec.md#GRPR-CPUSS-008) | `cpu_ss.sby` `no_reset`; "peripheral HTRANS not gated" mutant | ✅ done (bounded) |
| []{#V-CPUSS-CHK-009}`V-CPUSS-CHK-009` | Formal | The bank-switch register follows a reference written by the same transfers and survives CPU resets | [`GRPR-CPUSS-009`](spec.md#GRPR-CPUSS-009) | `cpu_ss.sby` | ✅ done (bounded) |
| []{#V-CPUSS-CHK-010}`V-CPUSS-CHK-010` | Sim | A SPI word store whose address phase sits in the bank-switch store's data phase completes with its data, and only then is the CPU reset | [`GRPR-CPUSS-010`](spec.md#GRPR-CPUSS-010), [`GRPR-CPUSS-011`](spec.md#GRPR-CPUSS-011) | `sw_reset_inflight`; fails on the old RTL (job 10386) | ✅ done (job 10387) |
| []{#V-CPUSS-CHK-011}`V-CPUSS-CHK-011` | Formal | Manager and subordinate rules hold with any reset source at any time, the debug module included | [`GRPR-CPUSS-010`](spec.md#GRPR-CPUSS-010), [`GRPR-CPUSS-011`](spec.md#GRPR-CPUSS-011) | `cpu_ss.sby` `full`, `no_dm_reset` | 🟨 partial: failed on #44 before the fix; rerun on `052a550` |
| []{#V-CPUSS-COV-001}`V-CPUSS-COV-001` | Coverage | Each reset source reached during a peripheral wait state, an ERROR, a RAM replay and an idle bus | [`GRPR-CPUSS-010`](spec.md#GRPR-CPUSS-010) | new covers in `cpu_ss.sby` | ⬜ planned |
| []{#V-CPUSS-CHK-012}`V-CPUSS-CHK-012` | Sim | Peripherals keep their state across a bank-switch reset: the SPI master FIFO still holds the bytes pushed before it | [`GRPR-CPUSS-012`](spec.md#GRPR-CPUSS-012) | `sw_reset_inflight` round 2 (STATUS, OVERFLOW, read-back) | ✅ done (job 10387) |
| []{#V-CPUSS-CHK-013}`V-CPUSS-CHK-013` | Sim | IDCODE reads `0x67`; DMI halt, abstract register read, SBA read and resume work through the DTM | [`GRPR-CPUSS-013`](spec.md#GRPR-CPUSS-013), [`GRPR-CPUSS-014`](spec.md#GRPR-CPUSS-014) | `hazard3_jtag` | ✅ done (job 10387) |
| []{#V-CPUSS-CHK-014}`V-CPUSS-CHK-014` | Sim | `ndmreset` and hart reset reset only the CPU and return it to `0x0`; halt-on-reset stops at the first instruction | [`GRPR-CPUSS-012`](spec.md#GRPR-CPUSS-012), [`GRPR-CPUSS-013`](spec.md#GRPR-CPUSS-013) | new `hazard3_jtag` case | ⬜ planned |
| []{#V-CPUSS-CHK-015}`V-CPUSS-CHK-015` | Sim | `dmihardreset` recovers a busy DMI without resetting the hart | [`GRPR-CPUSS-013`](spec.md#GRPR-CPUSS-013) | new `hazard3_jtag` case | ⬜ planned |
| []{#V-CPUSS-CHK-016}`V-CPUSS-CHK-016` | Sim | Each UART interrupt source traps once when enabled in `meiea` and not at all when disabled | [`GRPR-CPUSS-015`](spec.md#GRPR-CPUSS-015) | `sw_uart_irq` | ✅ done (job 10387) |

### 2a. Directed closure order

1. Rerun the `cpu_ss.sby` tasks on `052a550` ([`V-CPUSS-CHK-011`](#V-CPUSS-CHK-011)).
2. Add the reset-timing covers ([`V-CPUSS-COV-001`](#V-CPUSS-COV-001)). Promote any unreachable case to a finding.
3. Extend `test_hazard3.py` with hart reset, `ndmreset`, halt-on-reset and `dmihardreset` ([`V-CPUSS-CHK-014`](#V-CPUSS-CHK-014), `-015`).

## 3. Regression commands

```bash
# SoC simulation legs (from .github/sim-ci-targets.yaml)
FW_TEST=reset_inflight fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
FW_TEST=uart_irq       fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
fusesoc run --no-export --target=hazard3 sharc:soc_ip:grouper_soc_directed

# Formal, on branch work/hz-formal
make formal              # the tasks that must pass
sby -f hw/formal/cpu/cpu_ss.sby full
make formal-isa JOBS=5   # riscv-formal, about 10 h
```

## 4. Non-goals and boundaries

- ROM contents and the boot protocol belong to [rom_ss](../rom_ss/verification.md) and the
  [SoC plan](../../system/verification.md).
- The SRAM macros' own behaviour belongs to [ram_ss](../ram_ss/verification.md).
- Peripheral responses (wait states, ERROR) belong to [interconnect_ss](../interconnect/verification.md) and each
  peripheral's plan; here they are free inputs.
- The DTM's TCK-to-HCLK crossing is Hazard3's design; this plan checks only that it works in simulation.
