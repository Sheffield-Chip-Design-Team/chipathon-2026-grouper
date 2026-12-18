---
title: "GPIO verification plan"
---

**DUT:** `hw/rtl/gpio/ahb_gpio_ctrl.sv` (register block) and `hw/rtl/io_ss.sv` (pad mux), 20 pads.

**Scope:** the register block, the pad mux and the input path. The input synchronisers live in `grouper_soc_top`; their
timing is also covered by the [clocks and resets plan](../reset_clock/verification.md).

**Inputs reviewed:**
- the RTL at `052a550`;
- [GPIO specification](spec.md);
- `hw/tb/gpio/test_gpio.py` (20 tests, DUT `ahb_gpio_ctrl`);
- `hw/formal/gpio/` on `work/hz-formal`;
- `sw/tests/test_gpio_regs.c`, `test_gpio_echo.c`, `test_spi_m.c`, `test_qspi.c`;
- `.github/sim-ci-targets.yaml`; job 10387; the 2026-12-15 report.

## 1. Current methodology

**Today:**
- **Formal** (`ahb_gpio_ctrl.sby`, tasks `soc` and `generic`, unbounded) proves the AHB-Lite subordinate rules and an
  independent register model every cycle, from reset values to read data. `generic` allows any legal manager, so
  BUSY, bursts and locked transfers are covered. The IDLE and BUSY mutants are caught.
- **Directed cocotb** (`ahb_gpio_ctrl_directed`, 20 tests) checks the same behaviour by example.
- **Firmware** (`sw_gpio_regs`, `sw_gpio_echo`, and `sw_spi_m`/`sw_qspi` for the alternate functions) checks the
  integrated block with the real `io_ss` mux and pads.

**Coverage gaps:**
- The block-level DUT does not include `io_ss`, so the mux is covered only by firmware tests on the pads they use.
- Nothing checks that a pad in GPIO mode presents 0 to its peripheral.
- Nothing checks the synchroniser bypass.

### 1a. Coverage model

- pad × (`ALTSEL` 0/1) × (`OE` 0/1) × (`IE` 0/1) at the pad boundary;
- each alternate-function pad driving and, for inputs, receiving;
- `RO_MASK` patterns × write byte lanes;
- `SYNC_EN_N` 0/1 × input change phase.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-GPIO-STM-002}`V-GPIO-STM-002` | Formal | Every register's write, read-back and reset value match an independent model, for any legal manager | [`GRPR-GPIO-002`](spec.md#GRPR-GPIO-002), [`GRPR-GPIO-005`](spec.md#GRPR-GPIO-005), [`GRPR-GPIO-006`](spec.md#GRPR-GPIO-006), [`GRPR-GPIO-018`](spec.md#GRPR-GPIO-018) | `ahb_gpio_ctrl.sby` `soc`, `generic` | ✅ done (unbounded) |
| []{#V-GPIO-CHK-002}`V-GPIO-CHK-002` | Formal | AHB-Lite subordinate rules on every response, including the two-cycle ERROR and zero-wait OKAY to IDLE/BUSY | [`GRPR-GPIO-010`](spec.md#GRPR-GPIO-010), [`GRPR-GPIO-013`](spec.md#GRPR-GPIO-013), [`GRPR-GPIO-017`](spec.md#GRPR-GPIO-017) | `ahb_gpio_ctrl.sby`; BUSY and IDLE mutants caught | ✅ done (unbounded; #33 fix confirmed) |
| []{#V-GPIO-CHK-008}`V-GPIO-CHK-008` | Formal | The interrupt registers and `irq` match an independent model for any traffic and any pad input | [`GRPR-GPIO-021`](spec.md#GRPR-GPIO-021), [`GRPR-GPIO-022`](spec.md#GRPR-GPIO-022), [`GRPR-GPIO-023`](spec.md#GRPR-GPIO-023) | `ahb_gpio_ctrl.sby` `soc`, `generic` | ✅ done (unbounded) |
| []{#V-GPIO-DIR-009}`V-GPIO-DIR-009` | Sim | Off at reset; only pads 16–19; each polarity, enable and clear; a polarity change is not an edge; an edge beats a clear | [`GRPR-GPIO-021`](spec.md#GRPR-GPIO-021), [`GRPR-GPIO-022`](spec.md#GRPR-GPIO-022), [`GRPR-GPIO-023`](spec.md#GRPR-GPIO-023) | the five `test_irq_*` tests | ✅ done |
| []{#V-GPIO-DIR-001}`V-GPIO-DIR-001` | Sim | Every register reads 0 after reset | [`GRPR-GPIO-018`](spec.md#GRPR-GPIO-018) | `test_reset_values` | ✅ done (job 10387) |
| []{#V-GPIO-DIR-002}`V-GPIO-DIR-002` | Sim | Each RW register reads back what was written; bits 31:20 read 0 | [`GRPR-GPIO-002`](spec.md#GRPR-GPIO-002) | `test_register_readback`, `test_upper_bits_are_reserved` | ✅ done (job 10387) |
| []{#V-GPIO-DIR-003}`V-GPIO-DIR-003` | Sim | Writing one register leaves the others unchanged | [`GRPR-GPIO-002`](spec.md#GRPR-GPIO-002) | `test_registers_are_independent` | ✅ done (job 10387) |
| []{#V-GPIO-DIR-004}`V-GPIO-DIR-004` | Sim | `GPIO_IN` follows the pads, including pads in alternate-function mode and with `IE` clear; no read errors | [`GRPR-GPIO-004`](spec.md#GRPR-GPIO-004) | `test_gpio_in_tracks_pads`, `test_gpio_in_readable_when_muxed_away`, `test_gpio_in_ignores_ie`, `test_reads_never_error` | ✅ done (job 10387) |
| []{#V-GPIO-DIR-005}`V-GPIO-DIR-005` | Sim | Byte and halfword writes change only their lanes | [`GRPR-GPIO-009`](spec.md#GRPR-GPIO-009) | `test_byte_write_touches_one_lane`, `test_halfword_write_touches_one_lane` | ✅ done (job 10387) |
| []{#V-GPIO-DIR-006}`V-GPIO-DIR-006` | Sim | `RO_MASK` holds masked bits only, allows a write that changes no masked bit, respects byte lanes, and never blocks when 0 | [`GRPR-GPIO-007`](spec.md#GRPR-GPIO-007) | the four `test_ro_mask_*` tests | ✅ done (job 10387) |
| []{#V-GPIO-DIR-007}`V-GPIO-DIR-007` | Sim | Writes to `GPIO_IN` and to reserved offsets get the two-cycle ERROR and change nothing; the next access works | [`GRPR-GPIO-008`](spec.md#GRPR-GPIO-008), [`GRPR-GPIO-010`](spec.md#GRPR-GPIO-010), [`GRPR-GPIO-014`](spec.md#GRPR-GPIO-014) | `test_write_to_gpio_in_errors`, `test_write_to_reserved_errors`, `test_access_after_error` | ✅ done (job 10387) |
| []{#V-GPIO-DIR-008}`V-GPIO-DIR-008` | Sim | Valid accesses complete with no wait state; IDLE and BUSY change nothing | [`GRPR-GPIO-013`](spec.md#GRPR-GPIO-013), [`GRPR-GPIO-017`](spec.md#GRPR-GPIO-017) | `test_valid_access_has_no_wait_states`, `test_idle_transfers_are_ignored`, `test_busy_transfers_are_ignored` | ✅ done (job 10387) |
| []{#V-GPIO-STM-003}`V-GPIO-STM-003` | Sim | Firmware drives and reads GPIO pads through the real pads and `io_ss` | [`GRPR-GPIO-005`](spec.md#GRPR-GPIO-005), [`GRPR-GPIO-003`](spec.md#GRPR-GPIO-003) | `sw_gpio_regs`, `sw_gpio_echo` | ✅ done (job 10387) |
| []{#V-GPIO-CHK-003}`V-GPIO-CHK-003` | Sim | With `ALTSEL` set, the SPI master and QSPI drive and read their pads (pads 4–14) and the transfers to the PSRAM model succeed | [`GRPR-GPIO-003`](spec.md#GRPR-GPIO-003), [`GRPR-GPIO-006`](spec.md#GRPR-GPIO-006) | `sw_spi_m`, `sw_qspi` | ✅ done (job 10387) |
| []{#V-GPIO-COV-001}`V-GPIO-COV-001` | Coverage | Every pad × `ALTSEL` × `OE` combination at the pad boundary, including the GPIO-only pads 0–3 and 15–19 in alternate mode | [`GRPR-GPIO-003`](spec.md#GRPR-GPIO-003) | `hw/tb/io_ss/test_io_ss.py::test_pad_mux_cross` (`io_ss_directed`), 160/160 bins; an ungated-input mutant fails | ✅ done (local run 2026-12-17) |
| []{#V-GPIO-CHK-004}`V-GPIO-CHK-004` | Sim | A peripheral input pad in GPIO mode presents 0 to the peripheral, whatever the pad does | [`GRPR-GPIO-019`](spec.md#GRPR-GPIO-019) | `test_io_ss.py::test_input_pads_gated_in_gpio_mode`, 20/20 bins | ✅ done (local run 2026-12-17) |
| []{#V-GPIO-STM-001}`V-GPIO-STM-001` | Sim | Change a pad input at a random phase relative to `HCLK` | [`GRPR-GPIO-001`](spec.md#GRPR-GPIO-001) | `sw/tests/test_gpio_sync.c` + `drive_gpio_sync()` in `test_soc.py` (`sw_gpio_sync`): 64 changes at random 100 ps-grid phases, at least 8 phase deciles hit | ✅ done (local run 2026-12-17) |
| []{#V-GPIO-CHK-001}`V-GPIO-CHK-001` | Sim | The change reaches `GPIO_IN` after two clocks when synchronised and immediately when bypassed | [`GRPR-GPIO-001`](spec.md#GRPR-GPIO-001) | `drive_gpio_sync()`: synchronised pads read `[old, old, new]` over 0/1/2 edges, bypassed pads change at once; a swapped-synchroniser mutant fails | ✅ done (local run 2026-12-17) |
| []{#V-GPIO-CHK-005}`V-GPIO-CHK-005` | Analysis | The mux has no sequential element between peripheral and pad | [`GRPR-GPIO-015`](spec.md#GRPR-GPIO-015) | inspection of `io_ss.sv` (two `assign`s) | ANALYSIS |
| []{#V-GPIO-CHK-006}`V-GPIO-CHK-006` | Analysis | One clock (`HCLK`) and one asynchronous-assert reset (`HRESETn`) | [`GRPR-GPIO-011`](spec.md#GRPR-GPIO-011), [`GRPR-GPIO-012`](spec.md#GRPR-GPIO-012) | inspection; formal reset reasserted at any cycle | ANALYSIS |
| []{#V-GPIO-CHK-007}`V-GPIO-CHK-007` | Analysis | `NUM_GPIO` outside 16..32 fails elaboration | [`GRPR-GPIO-020`](spec.md#GRPR-GPIO-020) | inspection of `io_ss.sv` `check_num_gpio` | ANALYSIS |

### 2a. Directed closure order

1. An `io_ss` cocotb test (new core) for [`V-GPIO-COV-001`](#V-GPIO-COV-001) and [`V-GPIO-CHK-004`](#V-GPIO-CHK-004). It closes the mux at block level.
2. The synchroniser test ([`V-GPIO-STM-001`](#V-GPIO-STM-001)/`CHK-001`) at SoC level, where the synchronisers live.

## 3. Regression commands

```bash
fusesoc run --no-export ahb_gpio_ctrl_directed           # sharc:comms_ip:ahb_gpio_ctrl_directed
FW_TEST=gpio_regs fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
FW_TEST=gpio_echo fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
sby -f hw/formal/gpio/ahb_gpio_ctrl.sby                  # on work/hz-formal
```

## 4. Non-goals

- Pad-cell electrical behaviour for the `IE`, pull, input-type and slew controls. That belongs to the PDK pad cell;
  here only the control values are checked.
- Peripheral protocol on the alternate pads belongs to the SPI master and QSPI plans.
