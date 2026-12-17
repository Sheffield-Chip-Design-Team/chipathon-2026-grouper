---
title: "SPI master verification plan"
---

**DUT:** `hw/rtl/spi_m/ahb_spi_m.sv` with its TX/RX engines and two `small_sync_fifo`s (`FIFO_DEPTH` = 4).

**Scope:**
- the register interface and the word push;
- the transaction engine and the wire protocol in modes 0 and 3;
- the FIFOs, interrupts and reset behaviour.

Pad routing is in the [GPIO plan](../gpio/verification.md).

**Inputs reviewed:**
- the RTL at `052a550`;
- [SPI master specification](spec.md);
- `hw/rtl/spi_m/spi_m_bugs.md` (the bug tracker);
- `hw/tb/spi_m/test_spi_m.py` (26 tests, with an SPI monitor counting SCK cycles and CS windows and decoding MOSI);
- `sw/tests/test_spi_m.c` against the APS6404L model `hw/tb/models/aps6404l.py`;
- `sw/tests/test_reset_inflight.c`;
- `hw/formal/soc/periph_ss_fv.sv`;
- jobs 10386 and 10387.

## 1. Current methodology

**Today:**
- **Directed cocotb** (`ahb_spi_m_directed`) drives the AHB side cycle-accurately. An SPI monitor checks the wire: SCK
  cycles per byte, CS windows and the MOSI byte stream. 26 of 26 pass in job 10387. Before the #45 fix, job 10386 had
  25 of 26: `test_word_push_meets_full_fifo` failed.
- **Firmware** `sw_spi_m` does real APS6404L reads and writes through the pads. `sw_reset_inflight` checks that a word
  store survives a bank-switch reset next to it.
- **Formal** puts the whole SPI master behind the fabric (`periph_ss … soc`). That task found #45 (an IDLE stalled
  behind a store to a full FIFO). It passes on the fixed RTL (job 10391).

**Coverage gaps:**
- There is no functional coverage.
- Mode × command × divider × FIFO occupancy is sampled by a few directed points only.
- `FIFO_DEPTH` is only ever 4.

### 1a. Coverage model

- command shape: `CMD_EN` × `ADDR_EN` × `ADDR_BYTES` (1–3) × `DUMMY` (0, 8) × `DATA_EN` × `DIR`;
- mode (0, 3) × `CLKDIV` (0, 1, 255);
- `DATA` store `HSIZE` × `HADDR[1:0]` × TX occupancy (0–4) at the store;
- the events `UNDERRUN`, `OVERRUN`, `UNDERFLOW`, `OVERFLOW`, `CFG_ERR`, `TXN_COMPLETE` × `IRQ_EN`;
- reset and `ENABLE` clear in each transaction phase.

## 2. Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-SPIM-STM-001}`V-SPIM-STM-001` | Sim | Every register resets to its documented value; each field reads back at its bit position | [`GRPR-SPIM-001`](spec.md#GRPR-SPIM-001), [`GRPR-SPIM-012`](spec.md#GRPR-SPIM-012) | `test_reset_values`, `test_ctrl_fields`, `test_cmd_fields`, `test_addr_byte_strobes` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-001}`V-SPIM-CHK-001` | Sim | A write to `STATUS` gets the two-cycle ERROR; `IRQ_STATUS` bits clear only on a 1 | [`GRPR-SPIM-001`](spec.md#GRPR-SPIM-001), [`GRPR-SPIM-008`](spec.md#GRPR-SPIM-008) | `test_status_write_error`, `test_irq_status_w1c` | ✅ done (job 10387) |
| []{#V-SPIM-STM-002}`V-SPIM-STM-002` | Sim | Mode 3 transfers: SCK idles high and returns high | [`GRPR-SPIM-002`](spec.md#GRPR-SPIM-002), [`GRPR-SPIM-009`](spec.md#GRPR-SPIM-009) | `test_mode3` | ✅ done (job 10387) |
| []{#V-SPIM-COV-001}`V-SPIM-COV-001` | Sim | MOSI carries each byte MSB first, decoded by the monitor in mode 0 and mode 3 | [`GRPR-SPIM-003`](spec.md#GRPR-SPIM-003), [`GRPR-SPIM-002`](spec.md#GRPR-SPIM-002) | `test_spi_write`, `test_mode3` | ✅ done (job 10387) |
| []{#V-SPIM-STM-003}`V-SPIM-STM-003` | Sim | APS6404L `READ` (0x03), `FAST_READ` (0x0B), `WRITE` (0x02), `FAST_WRITE` (0x38) framing: opcode, 3-byte address, dummy, data | [`GRPR-SPIM-004`](spec.md#GRPR-SPIM-004), [`GRPR-SPIM-006`](spec.md#GRPR-SPIM-006) | `test_spi_write`, `test_fast_write`, `test_spi_read`, `test_fast_read` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-002}`V-SPIM-CHK-002` | Sim | Firmware writes and reads back an APS6404L model through the pads | [`GRPR-SPIM-004`](spec.md#GRPR-SPIM-004), [`GRPR-SPIM-005`](spec.md#GRPR-SPIM-005), [`GRPR-SPIM-007`](spec.md#GRPR-SPIM-007) | `sw_spi_m` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-003}`V-SPIM-CHK-003` | Check | Timing compatible with the RP2040 hardware SPI peripheral | [`GRPR-SPIM-INFO-001`](spec.md#GRPR-SPIM-INFO-001) | `test_rp2040_wire_timing`: no MOSI change on a sampling edge, CS_N low ≥ 1 HCLK before the first edge, the last sampling edge before CS_N rises, 80 edges for 5 bytes; modes 0/3 × CLKDIV 0/1/7. Fails at CLKDIV 0 (SPIM-ISSUE-034) and in mode 3 (SPIM-ISSUE-035), pinned by `test_mode0_div0_byte_hold` and `test_mode3_last_edge_at_deselect` (expect_fail) | 🟨 partial (local run 2026-12-17: passes in mode 0 at CLKDIV ≥ 1, the firmware's setting; 034/035 open) |
| []{#V-SPIM-STM-004}`V-SPIM-STM-004` | Sim | Command-only and 1-, 2- and 3-byte address transfers | [`GRPR-SPIM-005`](spec.md#GRPR-SPIM-005) | `test_cmd_only_transfer`, `test_addr_bytes_widths` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-004}`V-SPIM-CHK-004` | Sim | A TX FIFO that runs dry mid-transfer stalls SCK with CS held and sets `UNDERRUN`; the transfer resumes on the next push | [`GRPR-SPIM-007`](spec.md#GRPR-SPIM-007) | `test_tx_fifo_stall` | ✅ done (job 10387) |
| []{#V-SPIM-STM-005}`V-SPIM-STM-005` | Sim | `START` self-clears; `TXN_COMPLETE` sets once per transfer and drives `irq` when enabled | [`GRPR-SPIM-008`](spec.md#GRPR-SPIM-008) | `test_start_self_clears`, `test_irq_output` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-005}`V-SPIM-CHK-005` | Sim | Unequal CPOL/CPHA is refused with the two-cycle ERROR and leaves `CTRL` unchanged | [`GRPR-SPIM-016`](spec.md#GRPR-SPIM-016), [`GRPR-SPIM-009`](spec.md#GRPR-SPIM-009) | `test_illegal_mode_error_response` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-007}`V-SPIM-CHK-007` | Sim | SCK period = 2 × (`CLKDIV` + 1) system clocks, at the reset default and other settings | [`GRPR-SPIM-010`](spec.md#GRPR-SPIM-010), [`GRPR-SPIM-013`](spec.md#GRPR-SPIM-013) | `test_clkdiv_ratio` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-008}`V-SPIM-CHK-008` | Sim | SCK at the minimum (`CLKDIV` = 255) and maximum (`CLKDIV` = 0) rates | [`GRPR-SPIM-013`](spec.md#GRPR-SPIM-013) | `test_clkdiv_ratio` at CLKDIV 0, 3 and 255: period and 50 % duty | ✅ done (local run 2026-12-17) |
| []{#V-SPIM-CHK-009}`V-SPIM-CHK-009` | Sim | Every byte takes exactly 8 SCK cycles, and the last read bit is sampled before the phase ends | [`GRPR-SPIM-019`](spec.md#GRPR-SPIM-019), [`GRPR-SPIM-018`](spec.md#GRPR-SPIM-018) | the monitor's `sck_cycles` checks in `test_spi_write`, `test_spi_read`, `test_fast_read`, `test_cmd_only_transfer` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-006}`V-SPIM-CHK-006` | Sim | CS_N falls once per transfer, stays low through FIFO stalls, and rises at the end | [`GRPR-SPIM-020`](spec.md#GRPR-SPIM-020) | `cs_windows` checks in `test_spi_write`, `test_tx_fifo_stall` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-014}`V-SPIM-CHK-014` | Sim | Reset mid-transfer releases CS_N, empties both FIFOs and does not resume | [`GRPR-SPIM-021`](spec.md#GRPR-SPIM-021) | `test_reset_mid_transfer_drops` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-015}`V-SPIM-CHK-015` | Sim | Clearing `ENABLE` mid-transfer lets it finish; a `CTRL` write while busy is ignored and sets `CFG_ERR` | [`GRPR-SPIM-022`](spec.md#GRPR-SPIM-022) | `test_disable_mid_transfer_completes`, `test_cfg_err_start_while_busy` | ✅ done (job 10387) |
| []{#V-SPIM-STM-008}`V-SPIM-STM-008` | Sim | `TX_FLUSH` and `RX_FLUSH` empty their FIFOs | [`GRPR-SPIM-023`](spec.md#GRPR-SPIM-023) | `test_fifo_flush` | ✅ done (job 10387) |
| []{#V-SPIM-COV-002}`V-SPIM-COV-002` | Sim | The block elaborates and passes the directed suite with `FIFO_DEPTH` = 2 and 8 | [`GRPR-SPIM-023`](spec.md#GRPR-SPIM-023) | `ahb_spi_m_depth2` and `ahb_spi_m_depth8` (targets `depth2`/`depth8` of `spi_m_directed.core`), 34/34 each | ✅ done (local run 2026-12-17) |
| []{#V-SPIM-STM-010}`V-SPIM-STM-010` | Sim | `DATA` stores at every size and offset | [`GRPR-SPIM-024`](spec.md#GRPR-SPIM-024) | `test_word_push_wait_states`, `test_byte_push_is_zero_wait` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-010}`V-SPIM-CHK-010` | Sim | Wait states = lanes − 1 when the FIFO has room: 0, 1 and 3 | [`GRPR-SPIM-024`](spec.md#GRPR-SPIM-024) | `test_word_push_wait_states`, `test_byte_push_is_zero_wait` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-011}`V-SPIM-CHK-011` | Sim | Lanes reach the wire low lane first, none dropped or repeated | [`GRPR-SPIM-024`](spec.md#GRPR-SPIM-024) | `test_word_push_wait_states` (MOSI stream) | ✅ done (job 10387) |
| []{#V-SPIM-CHK-012}`V-SPIM-CHK-012` | Sim | A word store at every point of the FIFO draining: the bytes sent are a prefix of the word; OVERFLOW is set exactly when fewer than four went; an IDLE after the store never stalls | [`GRPR-SPIM-024`](spec.md#GRPR-SPIM-024), [`GRPR-SPIM-025`](spec.md#GRPR-SPIM-025) | `test_word_push_meets_full_fifo` (fails on the old RTL, job 10386), `test_tx_overrun` (byte store to a full FIFO) | ✅ done (job 10387) |
| []{#V-SPIM-CHK-016}`V-SPIM-CHK-016` | Sim | A word store whose data phase is followed at once by a CPU reset reaches the device intact | [`GRPR-SPIM-025`](spec.md#GRPR-SPIM-025) | `sw_reset_inflight` | ✅ done (job 10387) |
| []{#V-SPIM-CHK-017}`V-SPIM-CHK-017` | Formal | The SPI master answers every legal manager within AHB-Lite inside `periph_ss`, with no unbounded stall | [`GRPR-SPIM-001`](spec.md#GRPR-SPIM-001), [`GRPR-SPIM-025`](spec.md#GRPR-SPIM-025) | `periph_ss.sby` `soc`, `bmc` | ✅ done (bounded, job 10391) |
| []{#V-SPIM-CHK-013}`V-SPIM-CHK-013` | Sim | A push stall followed by an ERROR response: the ERROR's second cycle has `HREADYOUT` high | [`GRPR-SPIM-024`](spec.md#GRPR-SPIM-024), [`GRPR-SPIM-016`](spec.md#GRPR-SPIM-016) | `test_push_stall_then_error` | ✅ done (local run 2026-12-17) |
| []{#V-SPIM-CHK-018}`V-SPIM-CHK-018` | Sim | Byte and halfword writes to `CTRL` and `CMD`, with junk on the unselected lanes, change only their own fields and start nothing; a lane-1 `CTRL` write while BUSY is refused with `CFG_ERR` | [`GRPR-SPIM-026`](spec.md#GRPR-SPIM-026), [`GRPR-SPIM-022`](spec.md#GRPR-SPIM-022) | `test_ctrl_cmd_byte_lane_isolation` | ✅ done (job 10400) |
| []{#V-SPIM-CHK-019}`V-SPIM-CHK-019` | Sim | A lane-0 `CTRL` write takes exactly one wait state: legal pair then OKAY and the write lands; illegal pair then the 2-cycle ERROR and `CTRL` unchanged; a lane-1-only `CTRL` write takes none. Fails on the earlier combinational check (0 wait states) | [`GRPR-SPIM-016`](spec.md#GRPR-SPIM-016) | `test_ctrl_mode_check_is_registered` | ✅ done (17 Dec 2026, 28/28) |
| []{#V-SPIM-COV-005}`V-SPIM-COV-005` | Coverage | `HSIZE` × `HADDR[1:0]` × TX occupancy on `DATA` stores | [`GRPR-SPIM-024`](spec.md#GRPR-SPIM-024) | `test_data_store_cross`: 7 size/offset × occupancy 0..DEPTH, checked for waits, OVERFLOW and the bytes on MOSI | ✅ done (local run 2026-12-17) |

### 2a. Directed closure order

1. [`V-SPIM-CHK-013`](#V-SPIM-CHK-013) and [`V-SPIM-CHK-008`](#V-SPIM-CHK-008), both small additions to the directed suite.
2. The `FIFO_DEPTH` sweep ([`V-SPIM-COV-002`](#V-SPIM-COV-002)).
4. Define RP2040 compatibility criteria, or drop [`GRPR-SPIM-INFO-001`](spec.md#GRPR-SPIM-INFO-001).

## 3. Regression commands

```bash
fusesoc run --no-export ahb_spi_m_directed                 # 26 tests
FW_TEST=spi_m          fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
FW_TEST=reset_inflight fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
sby -f hw/formal/soc/periph_ss.sby soc                     # on work/hz-formal
```

## 4. Non-goals

- QSPI-mode commands: the SPI master is single-bit only. Quad access is the [QSPI](../qspi/verification.md) block's.
- Device timing margins at the pads: these are for STA and the board.
