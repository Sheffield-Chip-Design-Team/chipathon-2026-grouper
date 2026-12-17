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
- `hw/tb/qspi/test_qspi.py` (31 tests);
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
| []{#V-QSPI-DIR-001}`V-QSPI-DIR-001` | Sim | Register map including `MEMCFG` and its reset value, access sizes, and the two-cycle ERROR for misaligned and out-of-range accesses | [`GRPR-QSPI-001`](spec.md#GRPR-QSPI-001), [`GRPR-QSPI-022`](spec.md#GRPR-QSPI-022) | `test_register_map_sizes_and_ahb_error` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-002}`V-QSPI-DIR-002` | Sim | A bare single-bit opcode to the PSRAM; `0x35` sets `INIT_DONE` | [`GRPR-QSPI-027`](spec.md#GRPR-QSPI-027), [`GRPR-QSPI-004`](spec.md#GRPR-QSPI-004), [`GRPR-QSPI-003`](spec.md#GRPR-QSPI-003) | `test_single_spi_bare_opcode_and_init_done` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-003}`V-QSPI-DIR-003` | Sim | Each phase enable on its own and combined; the wire shows exactly the enabled phases | [`GRPR-QSPI-008`](spec.md#GRPR-QSPI-008), [`GRPR-QSPI-013`](spec.md#GRPR-QSPI-013) | `test_phase_enables` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-004}`V-QSPI-DIR-004` | Sim | Quad read with dummy cycles in mode 0 | [`GRPR-QSPI-007`](spec.md#GRPR-QSPI-007), [`GRPR-QSPI-010`](spec.md#GRPR-QSPI-010), [`GRPR-QSPI-013`](spec.md#GRPR-QSPI-013) | `test_quad_read_with_dummy_mode0` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-005}`V-QSPI-DIR-005` | Sim | Single-bit read on `SIO1`, and a quad write in mode 3 | [`GRPR-QSPI-007`](spec.md#GRPR-QSPI-007), [`GRPR-QSPI-009`](spec.md#GRPR-QSPI-009), [`GRPR-QSPI-010`](spec.md#GRPR-QSPI-010) | `test_single_spi_read_and_mode3_quad_write` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-006}`V-QSPI-DIR-006` | Sim | `START` and `CTRL` writes while busy are refused with `CFG_ERR`; W1C clears each flag | [`GRPR-QSPI-026`](spec.md#GRPR-QSPI-026), [`GRPR-QSPI-015`](spec.md#GRPR-QSPI-015) | `test_busy_cfg_error_and_w1c`, `test_manual_start_then_window_access` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-007}`V-QSPI-DIR-007` | Sim | Without `FLASH_WRITE_EN`, NOR program, erase, register-write and write-enable opcodes are refused with OKAY, `WRITE_BLOCKED` and `CMD` unchanged; read-only opcodes run; with it, a program runs on `CE_N[1]` | [`GRPR-QSPI-012`](spec.md#GRPR-QSPI-012), [`GRPR-QSPI-024`](spec.md#GRPR-QSPI-024), [`GRPR-QSPI-026`](spec.md#GRPR-QSPI-026) | `test_flash_write_protection` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-008}`V-QSPI-DIR-008` | Sim | PSRAM address with bit 23 set is refused with `ADDR_ERR`; `CPOL` ≠ `CPHA` is refused with `CFG_ERR` | [`GRPR-QSPI-014`](spec.md#GRPR-QSPI-014), [`GRPR-QSPI-009`](spec.md#GRPR-QSPI-009) | `test_address_error_and_invalid_spi_mode` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-009}`V-QSPI-DIR-009` | Sim | Chip select stays high for at least one SCK period between transactions | [`GRPR-QSPI-025`](spec.md#GRPR-QSPI-025) | `test_minimum_cs_high_interval` | ✅ done (job 10388) |
| []{#V-QSPI-DIR-010}`V-QSPI-DIR-010` | Sim | Window reads and writes to both devices, sub-word accesses, streaming and restarts; NOR window write and NOR address past 4 MiB are AHB ERRORs | [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028), [`GRPR-QSPI-012`](spec.md#GRPR-QSPI-012) | the `test_memory_mapped_*` tests | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-011}`V-QSPI-DIR-011` | Sim | PSRAM at `CLKDIV` ≠ 0 (bare opcode included), single-bit PSRAM with address or data, and more than 8 wait cycles are refused, for `START` (OKAY + `CFG_ERR`) and the window (ERROR + `CFG_ERR`); 8 wait cycles run | [`GRPR-QSPI-029`](spec.md#GRPR-QSPI-029), [`GRPR-QSPI-013`](spec.md#GRPR-QSPI-013) | `test_psram_tcem_limits`, `test_psram_qpi_only_policy`, `test_window_rejects_unsupported_spi_mode` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-012}`V-QSPI-DIR-012` | Sim | A long sequential window stream is cut into transactions of at most 80 cycles with no word lost or repeated, at the tapeout `STREAM_MAX_CYCLES` | [`GRPR-QSPI-029`](spec.md#GRPR-QSPI-029), [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028) | `test_memory_mapped_stream_respects_tcem` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-013}`V-QSPI-DIR-013` | Sim | WP#/HOLD# high through single-bit transfers in modes 0 and 3, released with CE# | [`GRPR-QSPI-030`](spec.md#GRPR-QSPI-030) | `test_single_bit_wp_hold_released_with_ce` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-014}`V-QSPI-DIR-014` | Sim | The window uses `MEMCFG`, not `CMD`; a `MEMCFG` write directly before a window access takes effect for it | [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028) | `test_window_config_independent_of_cmd`, `test_memcfg_write_then_window_access` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-DIR-016}`V-QSPI-DIR-016` | Sim | A window write at the top PSRAM word followed by one at `0x00_0000` runs as two transfers, each with its own address, not one stream past the end of the array | [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028) | `test_memory_mapped_no_stream_across_top` | ✅ done (local, 17 Dec 2026) |
| []{#V-QSPI-DIR-015}`V-QSPI-DIR-015` | Sim | `INIT_DONE` cleared by `0x99` and `0xF5`, not by `0x66` | [`GRPR-QSPI-027`](spec.md#GRPR-QSPI-027) | `test_init_done_cleared_by_psram_reset` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-FV-001}`V-QSPI-FV-001` | Formal | Block properties in `hw/formal/qspi/ahb_qspi_fv.sv` (unbounded, `abc pdr`): bus legality, WP#/HOLD#, the PSRAM policy, NOR protection, refused-`START` behaviour, the owner bit, `MEMCFG`, `INIT_DONE` and TX stability at the sample edge | [`GRPR-QSPI-009`](spec.md#GRPR-QSPI-009), [`GRPR-QSPI-012`](spec.md#GRPR-QSPI-012), [`GRPR-QSPI-026`](spec.md#GRPR-QSPI-026), [`GRPR-QSPI-027`](spec.md#GRPR-QSPI-027), [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028), [`GRPR-QSPI-030`](spec.md#GRPR-QSPI-030) | `ahb_qspi.sby` `prove`, `generic`, `live`, `cover` | see `reports/qspi_review_16_12_2026.md` |
| []{#V-QSPI-FV-002}`V-QSPI-FV-002` | Formal | `CE_N[0]` low for at most 80 cycles in every reachable run | [`GRPR-QSPI-029`](spec.md#GRPR-QSPI-029) | `ahb_qspi.sby` `tcem` | see `reports/qspi_review_16_12_2026.md` |
| []{#V-QSPI-FV-003}`V-QSPI-FV-003` | Formal | Window data integrity against a decoder of the serial bus: opcode and address of every window transfer, every data byte in range, in its lane and equal to `HWDATA` (writes) or returned in `HRDATA` (reads), no response before every byte has crossed, whole bytes only, nothing past the top of the array | [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028), [`GRPR-QSPI-031`](spec.md#GRPR-QSPI-031) | `ahb_qspi.sby` `data`, `datacover` | see `reports/qspi_review_16_12_2026.md` |
| []{#V-QSPI-CHK-021}`V-QSPI-CHK-021` | STA | The SIO input path with the synchronisers bypassed, against a clock generated on the SCK pad, in all three corners | [`GRPR-QSPI-018`](spec.md#GRPR-QSPI-018) | `librelane/classic/grouper_chip_core.sdc`; OpenSTA on the signed-off netlist | ✅ done (pre-fix netlist; rerun after PnR) |
| []{#V-QSPI-CHK-022}`V-QSPI-CHK-022` | Sim | Firmware enters QPI at `CLKDIV` 0 and uses the window against the APS6404L model in QPI, which refuses non-QPI opcodes | [`GRPR-QSPI-028`](spec.md#GRPR-QSPI-028), [`GRPR-QSPI-029`](spec.md#GRPR-QSPI-029), [`GRPR-QSPI-003`](spec.md#GRPR-QSPI-003) | `sw_qspi_mem` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-CHK-023}`V-QSPI-CHK-023` | Sim | A routine copied into the PSRAM runs from the window: a loop, stores to RAM, a call into RAM and back, a window load, 32- and 16-bit instructions; the PSRAM model sees Fast Read Quad fetches from that range, at least one streamed | [`GRPR-QSPI-031`](spec.md#GRPR-QSPI-031) | `sw_qspi_xip` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-CHK-024}`V-QSPI-CHK-024` | Sim | JTAG System Bus Access reads and writes the window while the CPU polls it and while halted; a window read at `CLKDIV` 1 returns `sberror` 2, sets `CFG_ERR` and never reaches the PSRAM | [`GRPR-QSPI-032`](spec.md#GRPR-QSPI-032) | `sw_qspi_dbg` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-CHK-025}`V-QSPI-CHK-025` | Sim | The ROM bootloader, driven over the UART, brings the PSRAM up in QPI, loads `stdlib_mem` linked for the PSRAM into the window, and boots it through a RAM jump stub; the test passes with every fetch from the PSRAM model, the first at `reset_vec` | [`GRPR-QSPI-033`](spec.md#GRPR-QSPI-033) | `sw_psram_boot` | ✅ done (local, 16 Dec 2026) |
| []{#V-QSPI-CHK-026}`V-QSPI-CHK-026` | Sim | The same loop, straight-line and compiled CRC-32 routines, copied to RAM and to the PSRAM window, return the same results from both; `mcycle` counts for each are logged | [`GRPR-QSPI-031`](spec.md#GRPR-QSPI-031) | `sw_qspi_bench` | ✅ done (local, 17 Dec 2026) |
| []{#V-QSPI-CHK-016}`V-QSPI-CHK-016` | Sim | Firmware brings the PSRAM model up into QPI and writes and reads it back through pads 8–14 | [`GRPR-QSPI-003`](spec.md#GRPR-QSPI-003), [`GRPR-QSPI-006`](spec.md#GRPR-QSPI-006), [`GRPR-QSPI-004`](spec.md#GRPR-QSPI-004) | `sw_qspi` | ✅ done (job 10387) |
| []{#V-QSPI-CHK-017}`V-QSPI-CHK-017` | Formal | The block's AHB-Lite responses inside `periph_ss`, for any legal manager | [`GRPR-QSPI-001`](spec.md#GRPR-QSPI-001) | `periph_ss.sby` `soc_waived` | ✅ done (bounded) |
| []{#V-QSPI-CHK-018}`V-QSPI-CHK-018` | Sim | Single-bit and quad reads of a N25Q032A model on `CE_N[1]` | [`GRPR-QSPI-002`](spec.md#GRPR-QSPI-002) | `hw/tb/qspi/test_qspi_n25q.py` (`ahb_qspi_n25q`) against `hw/tb/models/n25q032a.py`: READ ID, READ 0x03 through the window, FAST READ, switch to quad I/O, then 0xEB window reads at 10 and 6 dummy clocks; a wrong-opcode mutant fails | ✅ done (local run 2026-12-17) |
| []{#V-QSPI-CHK-019}`V-QSPI-CHK-019` | Sim | The initialisation transaction completes in under 1 ms at the reset clock | [`GRPR-QSPI-021`](spec.md#GRPR-QSPI-021) | `test_single_spi_bare_opcode_and_init_done` (measure elapsed time) | 🟨 partial: holds by arithmetic (one 8-bit transaction at 5 MHz); add the measurement |
| []{#V-QSPI-CHK-020}`V-QSPI-CHK-020` | Analysis | One clock (`HCLK`), one reset (`HRESETn`), no synchronisers inside the block | [`GRPR-QSPI-016`](spec.md#GRPR-QSPI-016), [`GRPR-QSPI-017`](spec.md#GRPR-QSPI-017), [`GRPR-QSPI-018`](spec.md#GRPR-QSPI-018) | inspection of `ahb_qspi.sv` and `qspi.sv` | ANALYSIS |
| []{#V-QSPI-COV-004}`V-QSPI-COV-004` | Coverage | The cross in section 1a | [`GRPR-QSPI-008`](spec.md#GRPR-QSPI-008) | `hw/tb/qspi/test_qspi_cross.py` (`ahb_qspi_cross`): 128/128 command bins each checked SCK by SCK or as a refusal, 12/12 mode×CLKDIV×width, 12+4 refusal combinations, W1C at −1/0/+1 cycles from DONE; W1C-priority and dummy-limit mutants fail | ✅ done (local run 2026-12-17) |

The pre-RTL plan's items (stimulus 001–014, check 001–015, coverage 001–003 in the `V-QSPI` series) are superseded by the items
above, and their numbers are not reused.

## 3. Regression commands

```bash
fusesoc run --no-export ahb_qspi_directed
make formal FORMAL_TASKS='qspi/ahb_qspi.sby:prove qspi/ahb_qspi.sby:tcem'
FW_TEST=qspi fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
```

The `ahb_qspi_directed` leg needs `lz4.h` for its FST trace. On the cluster, run it with VCD tracing, as job 10388 did.

## 4. Non-goals

- NOR erase and program sequences. Firmware composes them from single transactions.
