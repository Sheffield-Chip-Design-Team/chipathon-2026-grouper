---
title: "ram_ss verification plan"
---

**DUT:** `hw/rtl/ram_ss.sv`, with `hw/pd/wrappers/sram1024x8_wrapper.sv` and the macro's behavioural model.

**Scope:** banking, byte lanes and read data selection. Collision handling is `cpu_ss`'s ([`GRPR-CPUSS-006`](../cpu_ss/spec.md#GRPR-CPUSS-006)).

**Inputs reviewed:**
- `hw/rtl/ram_ss.sv` at `052a550`;
- the GLS suite (`test_ram_roundtrip`, `test_ram_banks`);
- `hw/formal/cpu/cpu_ss.sby` (RAM model);
- the firmware legs, whose code and stack live in this RAM.

## 1. Current methodology

**Today:**
- Every firmware leg runs from this RAM, so gross faults would fail everything.
- The two GLS tests check round trips and bank separation on the signed-off netlist with the macro model, under 0, 1
  and random flop initialisation.
- The formal `cpu_ss` harness uses a behavioural RAM that encodes [`GRPR-RAM-002`](spec.md#GRPR-RAM-002) and `-004` as assumptions. It does
  not prove them of `ram_ss`.

**Coverage gap:** no RTL-level test sweeps every byte-lane strobe pattern against both banks.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-RAM-CHK-001}`V-RAM-CHK-001` | Sim | Words written to bank 0 and bank 1 at the same `ram_addr[9:0]` read back independently | [`GRPR-RAM-001`](spec.md#GRPR-RAM-001) | GLS `test_ram_banks` | ✅ done (report) |
| []{#V-RAM-CHK-002}`V-RAM-CHK-002` | Sim | Write/read round trips over the address range | [`GRPR-RAM-001`](spec.md#GRPR-RAM-001), [`GRPR-RAM-004`](spec.md#GRPR-RAM-004) | GLS `test_ram_roundtrip` | ✅ done (report) |
| []{#V-RAM-CHK-003}`V-RAM-CHK-003` | Formal | `cpu_ss` never asserts `ram_read` and `ram_write` in the same cycle | [`GRPR-RAM-002`](spec.md#GRPR-RAM-002) | `RAM_SINGLE_PORT` in `hw/formal/cpu/cpu_ss_fv.sv` (`cpu_ss.sby` tasks `full`, `no_dm_reset`, `no_reset`; bounded, depth 20) | ✅ done (bounded proof) |
| []{#V-RAM-CHK-004}`V-RAM-CHK-004` | Sim | Byte and halfword stores at each offset change only their lanes, in both banks | [`GRPR-RAM-003`](spec.md#GRPR-RAM-003) | `sw_stdlib_mem` (exercises byte/halfword stores indirectly) | 🟨 partial: add a directed lane sweep |
| []{#V-RAM-CHK-005}`V-RAM-CHK-005` | Sim | Read data holds between reads, including across a write to the other bank | [`GRPR-RAM-004`](spec.md#GRPR-RAM-004) | `hw/tb/ram_ss/test_ram_ss.py::test_read_data_holds` (`ram_ss_directed`), 6/6 bins, against the vendor macro model's Q-on-write behaviour | ✅ done (local run 2026-12-17) |

## 3. Regression commands

```bash
FW_TEST=stdlib_mem fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
python3 hw/tb/top/run_chip_core_gl.py           # GLS, needs a netlist in final/nl
```

## 4. Non-goals

- Macro timing and power: owned by the macro's characterisation and STA.
