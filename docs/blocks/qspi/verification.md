---
title: "QSPI verification plan"
---

**DUT:** `hw/rtl/qspi/ahb_qspi.sv` and `hw/rtl/qspi/qspi.sv`.

**Scope:**
- the register interface and the checks at START;
- the transaction engine in single-bit and quad modes, and the chip selects;
- the PSRAM initialisation flag.

Pad routing is in the [GPIO plan](../gpio/verification.md).

**Inputs reviewed:**
- the RTL at `052a550`;
- [QSPI specification](spec.md);
- `hw/tb/qspi/test_qspi.py` (9 tests);
- `sw/tests/test_qspi.c` against the APS6404L model;
- `hw/formal/soc/periph_ss_fv.sv`;
- jobs 10387 and 10388.

## 1. Current methodology

**Today:**
- **Directed cocotb** (`ahb_qspi_directed`, 9 tests) covers the register map, both modes, phases, the error flags and
  chip-select spacing. 9/9 pass in job 10388; job 10387 could not build it for lack of `lz4.h`.
- **Firmware** `sw_qspi` initialises the PSRAM model into QPI mode and does quad reads and writes through the pads.
- **Formal:** `periph_ss … soc_waived` proves the block's AHB-Lite responses inside the fabric (bounded).

**Coverage gaps:**
- No NOR flash model exists, so NOR reads are checked only at the wire.
- There is no functional coverage of opcode × mode × phases × divider.

### 1a. Coverage model

- `QUAD_MODE` × `TARGET` × `ADDR_EN` × `DATA_EN` × `DIR` × `DUMMY` (0, 1, 8, 255);
- mode 0/3 × `CLKDIV` (0, 1, 255);
- every START refusal reason, alone and together;
- a W1C clear coinciding with the event it clears.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-QSPI-DIR-001}`V-QSPI-DIR-001` | Sim | Register map, access sizes, and the two-cycle ERROR for misaligned and out-of-range accesses | [`GRPR-QSPI-001`](spec.md#GRPR-QSPI-001), [`GRPR-QSPI-022`](spec.md#GRPR-QSPI-022) | `test_register_map_sizes_and_ahb_error` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-002}`V-QSPI-DIR-002` | Sim | A bare single-bit opcode to the PSRAM; `0x35` sets `INIT_DONE` | [`GRPR-QSPI-027`](spec.md#GRPR-QSPI-027), [`GRPR-QSPI-004`](spec.md#GRPR-QSPI-004), [`GRPR-QSPI-003`](spec.md#GRPR-QSPI-003) | `test_single_spi_bare_opcode_and_init_done` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-003}`V-QSPI-DIR-003` | Sim | Each phase enable on its own and combined; the wire shows exactly the enabled phases | [`GRPR-QSPI-008`](spec.md#GRPR-QSPI-008), [`GRPR-QSPI-013`](spec.md#GRPR-QSPI-013) | `test_phase_enables` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-004}`V-QSPI-DIR-004` | Sim | Quad read with dummy cycles in mode 0 | [`GRPR-QSPI-007`](spec.md#GRPR-QSPI-007), [`GRPR-QSPI-010`](spec.md#GRPR-QSPI-010), [`GRPR-QSPI-013`](spec.md#GRPR-QSPI-013) | `test_quad_read_with_dummy_mode0` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-005}`V-QSPI-DIR-005` | Sim | Single-bit read on `SIO1`, and a quad write in mode 3 | [`GRPR-QSPI-007`](spec.md#GRPR-QSPI-007), [`GRPR-QSPI-009`](spec.md#GRPR-QSPI-009), [`GRPR-QSPI-010`](spec.md#GRPR-QSPI-010) | `test_single_spi_read_and_mode3_quad_write` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-006}`V-QSPI-DIR-006` | Sim | `START` and `CTRL` writes while busy are refused with `CFG_ERR`; W1C clears each flag | [`GRPR-QSPI-026`](spec.md#GRPR-QSPI-026), [`GRPR-QSPI-015`](spec.md#GRPR-QSPI-015) | `test_busy_cfg_error_and_w1c` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-007}`V-QSPI-DIR-007` | Sim | A NOR write without `FLASH_WRITE_EN` is refused with `WRITE_BLOCKED`; with it, it runs on `CE_N[1]` | [`GRPR-QSPI-012`](spec.md#GRPR-QSPI-012), [`GRPR-QSPI-024`](spec.md#GRPR-QSPI-024) | `test_flash_write_protection_and_two_cycle_error` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-008}`V-QSPI-DIR-008` | Sim | PSRAM address with bit 23 set is refused with `ADDR_ERR`; `CPOL` ≠ `CPHA` is refused with `CFG_ERR` | [`GRPR-QSPI-014`](spec.md#GRPR-QSPI-014), [`GRPR-QSPI-009`](spec.md#GRPR-QSPI-009) | `test_address_error_and_invalid_spi_mode` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-009}`V-QSPI-DIR-009` | Sim | Chip select stays high for at least one SCK period between transactions | [`GRPR-QSPI-025`](spec.md#GRPR-QSPI-025) | `test_minimum_cs_high_interval` | ✅ done (job 10388) |
| []{#V-QSPI-CHK-016}`V-QSPI-CHK-016` | Sim | Firmware brings the PSRAM model up into QPI and writes and reads it back through pads 8–14 | [`GRPR-QSPI-003`](spec.md#GRPR-QSPI-003), [`GRPR-QSPI-006`](spec.md#GRPR-QSPI-006), [`GRPR-QSPI-004`](spec.md#GRPR-QSPI-004) | `sw_qspi` | ✅ done (job 10387) |
| []{#V-QSPI-CHK-017}`V-QSPI-CHK-017` | Formal | The block's AHB-Lite responses inside `periph_ss`, for any legal manager | [`GRPR-QSPI-001`](spec.md#GRPR-QSPI-001) | `periph_ss.sby` `soc_waived` | ✅ done (bounded) |
| []{#V-QSPI-CHK-018}`V-QSPI-CHK-018` | Sim | Single-bit and quad reads of a N25Q032A model on `CE_N[1]` | [`GRPR-QSPI-002`](spec.md#GRPR-QSPI-002) | new test with a NOR model | ⬜ planned |
| []{#V-QSPI-CHK-019}`V-QSPI-CHK-019` | Sim | The initialisation transaction completes in under 1 ms at the reset clock | [`GRPR-QSPI-021`](spec.md#GRPR-QSPI-021) | `test_single_spi_bare_opcode_and_init_done` (measure elapsed time) | 🟨 partial: holds by arithmetic (one 8-bit transaction at 5 MHz); add the measurement |
| []{#V-QSPI-CHK-020}`V-QSPI-CHK-020` | Analysis | One clock (`HCLK`), one reset (`HRESETn`), no synchronisers inside the block | [`GRPR-QSPI-016`](spec.md#GRPR-QSPI-016), [`GRPR-QSPI-017`](spec.md#GRPR-QSPI-017), [`GRPR-QSPI-018`](spec.md#GRPR-QSPI-018) | inspection of `ahb_qspi.sv` and `qspi.sv` | ANALYSIS |
| []{#V-QSPI-COV-004}`V-QSPI-COV-004` | Coverage | The cross in section 1a | [`GRPR-QSPI-008`](spec.md#GRPR-QSPI-008) | coverage collector | ⬜ planned |

The pre-RTL plan's items (stimulus 001–014, check 001–015, coverage 001–003 in the `V-QSPI` series) are superseded by the items
above, and their numbers are not reused.

## 3. Regression commands

```bash
fusesoc run --no-export ahb_qspi_directed
FW_TEST=qspi fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
```

The `ahb_qspi_directed` leg needs `lz4.h` for its FST trace. On the cluster, run it with VCD tracing, as job 10388 did.

## 4. Non-goals

- NOR erase and program sequences. Firmware composes them from single transactions.
