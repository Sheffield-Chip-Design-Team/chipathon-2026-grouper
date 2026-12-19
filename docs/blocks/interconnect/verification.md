---
title: "interconnect_ss verification plan"
---

**DUT:** `hw/rtl/interconnect_ss.sv`, in `periph_ss`.

**Scope:** decode, fan-out, response routing and the default subordinate. Each peripheral's own responses are in its
own plan.

**Inputs reviewed:**
- `hw/rtl/interconnect_ss.sv` and `periph_ss.sv` at `052a550`;
- `hw/formal/interconnect/interconnect_ss_fv.sv` and `hw/formal/soc/periph_ss_fv.sv` on `work/hz-formal`;
- the 2026-12-15 verification report.

## 1. Current methodology

**Today:** the fabric is closed mainly by formal.

- `interconnect … ship` and `debug` are unbounded proofs. They check the AHB-Lite checker on the manager port and on
  every slot port, and the decode against an independently written firmware map (`sw/src/config.h`). They also check
  `XBAR_HSEL_ONEHOT`, `XBAR_ROUTE_*` and the default subordinate's ERROR.
- `ship_mapped` repeats the proof on the synthesised netlist.
- `soc … soc_waived` puts the real peripherals behind the fabric (BMC 80).
- Every firmware leg uses the fabric.

The full `soc … soc` and `soc … bmc` tasks, which failed on the SPI master's issue #45, pass on the fixed RTL
(job 10391).

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-IC-CHK-001}`V-IC-CHK-001` | Formal | The decode equals the firmware's map for the ship and debug builds; at most one `HSEL` | [`GRPR-IC-001`](spec.md#GRPR-IC-001) | `interconnect … ship`, `debug`, `ship_mapped` (`XBAR_HSEL_ONEHOT`, reference map) | ✅ done (unbounded) |
| []{#V-IC-CHK-002}`V-IC-CHK-002` | Formal | Each slot carries the manager's address phase and write data unchanged | [`GRPR-IC-002`](spec.md#GRPR-IC-002) | `interconnect … ship` (`XBAR_FANOUT`) | ✅ done (unbounded) |
| []{#V-IC-CHK-003}`V-IC-CHK-003` | Formal | The owning slot's `HREADYOUT`, `HRESP` and `HRDATA` reach the manager for its whole data phase | [`GRPR-IC-003`](spec.md#GRPR-IC-003) | `interconnect … ship` (`XBAR_ROUTE_READY`, `_RESP`, `_RDATA`) | ✅ done (unbounded) |
| []{#V-IC-CHK-004}`V-IC-CHK-004` | Formal | NONSEQ to an unmapped address gets a two-cycle ERROR; IDLE/BUSY get a zero-wait OKAY | [`GRPR-IC-004`](spec.md#GRPR-IC-004) | `interconnect … ship` (ERRS rules; #32 fix confirmed) | ✅ done (unbounded) |
| []{#V-IC-CHK-005}`V-IC-CHK-005` | Formal | The fabric with the real peripherals behind it answers every legal manager within AHB-Lite | [`GRPR-IC-003`](spec.md#GRPR-IC-003), [`GRPR-IC-004`](spec.md#GRPR-IC-004) | `soc … soc`, `soc … bmc` | ✅ done (bounded, job 10391) |
| []{#V-IC-CHK-006}`V-IC-CHK-006` | Sim | A read of the old SPI slave window `0x8000_7000` returns a bus fault to firmware and `HRDATA` = `0xBAADBEEF` | [`GRPR-IC-004`](spec.md#GRPR-IC-004), [`GRPR-IC-005`](spec.md#GRPR-IC-005) | `sw/tests/test_bus_fault.c` (`sw_bus_fault`): load and store fault with mcause 5/7, rd unchanged; `FabricErrorMonitor` checks the two-cycle ERROR and `HRDATA` = `0xBAADBEEF`; an `HRDATA` mutant fails | ✅ done (local run 2026-12-17) |

## 3. Regression commands

```bash
# on branch work/hz-formal
sby -f hw/formal/interconnect/interconnect_ss.sby ship
sby -f hw/formal/soc/periph_ss.sby soc
```

## 4. Non-goals

- Peripheral wait-state lengths and their own ERROR cases belong to each peripheral's plan.
