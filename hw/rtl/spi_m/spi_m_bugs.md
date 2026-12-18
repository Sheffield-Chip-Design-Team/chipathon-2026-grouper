
## Known Issues

Status of `hw/rtl/spi_m/` against the [SPI Master Specification](../../../docs/hardware/design/blocks/SPI%20Master%20Specification.md), updated **29 August 2026**.

The block is **functional**. All four required commands (`SPI_READ`,
`FAST_READ`, `SPI_WRITE`, `FAST_WRITE` — `GRPR-SPIM-006`) produce a correct
waveform, in both mode 0 and mode 3, and are checked byte-for-byte against the
decoded MOSI stream by `hw/tb/spi_m/test_spi_m.py` (25 tests, all passing).
`ahb_spi_m_directed` is registered in `.github/sim-ci-targets.yaml`.

The block is now **integrated**: `hw/rtl/periph_ss.sv` instantiates `ahb_spi_m`
in the SPI Master fabric slot, with its pads routed through `io_ss` onto GPIO
pins 4–7. `sw/tests/test_spi_m.c` drives it at the top level against an
APS6404L device model (`hw/tb/models/aps6404l.py`), registered in
`.github/sim-ci-targets.yaml` as `sw_spi_m`.

The block's pad ports were renamed from `SPI_MOSI`/`SPI_SCK`/`SPI_CS_N`/
`SPI_MISO` to `spi_m_mosi_o`/`spi_m_sck_o`/`spi_m_cs_n_o`/`spi_m_miso_i`, which
matches both the specification's IO table and the surrounding RTL's naming.

### Fixed

| ID | Issue | Fix |
|---|---|---|
| `SPIM-ISSUE-001` | Phase FSM not gated on the SPI clock enable | Every phase counter now advances only on `sck_sample`, one pulse per SCK period (since `SPIM-ISSUE-036`, the trailing edge). |
| `SPIM-ISSUE-002` | Command phase skipped, opcode never transmitted | Fixed by `-001`, plus keying the shift-data mux on `next_state` so the entry load sees the right source. |
| `SPIM-ISSUE-004` | Data phase could hang, divider-dependent | Fixed by `-001`; behaviour is now independent of `CLKDIV`. |
| `SPIM-ISSUE-005` | `CMD.START` did not self-clear | START is a single-cycle pulse; `test_start_self_clears` asserts exactly one CS_N window. |
| `SPIM-ISSUE-006` | Dummy cycles emitted at half the programmed count | `dummy_count` advances on `sck_sample`, i.e. whole SCK periods. |
| `SPIM-ISSUE-007` | RX datapath free-running, ignored `CMD.DIR` | `spi_m_rx` is gated on `data_phase && dir` and samples once per SCK period. |
| `SPIM-ISSUE-008` | RX ignored `CPOL`/`CPHA` | RX samples on `sck_sample`, the trailing edge of each SCK period (see `SPIM-ISSUE-036`). |
| `SPIM-ISSUE-009` | `CMD.DIR` unused in the transmit datapath | MOSI is driven only in CMD/ADDR and in a **write** data phase. |
| `SPIM-ISSUE-010` | First TX data byte was `0x00` | A holding register absorbs `small_sync_fifo`'s one-cycle read latency. |
| `SPIM-ISSUE-011` | `DATA` reads returned the previous byte | The RX pop is issued in the AHB *address* phase, so the FIFO's registered `rdata` is valid in the data phase. |
| `SPIM-ISSUE-012` | Address phase sent the wrong bytes, one too many | `addr_shift` is pre-aligned at START so the low-order `ADDR_BYTES+1` bytes are sent MSB-first; the count compares correctly. |
| `SPIM-ISSUE-013` | `HWDATA` captured one cycle early | Register writes use `HWDATA` directly in the data phase. The TB now uses the shared `hw/tb/tb_utils/ahb_utils.py` driver, which drives `HWDATA` in the correct phase. |
| `SPIM-ISSUE-014` | No AHB error response | Two-cycle ERROR: `HREADYOUT` low with `HRESP` high, then `HREADYOUT` high with `HRESP` high. |
| `SPIM-ISSUE-018` | In-transfer FIFO over/underrun not detected | `rx_overrun` and `tx_underrun` are reported by the core and latched into `IRQ_STATUS`. |
| `SPIM-ISSUE-019` | `ADDR` writes ignored byte strobes | All four byte lanes are qualified on `byte_select_r`. |
| `SPIM-ISSUE-022` | No FIFO flush path | `CMD.RX_FLUSH` / `CMD.TX_FLUSH` (bits 28/29) drive the FIFO flush inputs. |
| `SPIM-ISSUE-025` | SCK divider free-ran; no CS hold | SCK is held at its idle level while idle; `CS_N` covers `ST_DONE`. **Not fully met until 17 Dec 2026:** the divider still free-ran, so the first SCK edge came anywhere from one `HCLK` to a half period after `CS_N` fell (one `HCLK` at `CLKDIV` 2). The divider is now held while SCK is not running, so CS setup is a half period at every divider. |
| `SPIM-ISSUE-034` | **At `CLKDIV` 0, MOSI changed on a sampling edge once per byte**, and in mode 0 every bit was launched one `HCLK` before its sampling edge whatever the divider (found 17 Dec 2026 by `test_rp2040_wire_timing`) | MOSI is registered and changes only together with an SCK edge: the trailing edge in CPHA=0 (the first bit of a phase is set up when it starts), the leading edge in CPHA=1. Every bit has a half period of setup and hold at every divider. Checked by `test_mode0_div0_byte_hold`, `test_rp2040_wire_timing` and the formal property `SPIM_WIRE_MOSI_ON_FALL`. |
| `SPIM-ISSUE-035` | **In mode 3 the last sampling edge coincided with `CS_N` rising** | `ST_HOLD` keeps `CS_N` low for a half period after the last SCK edge. Checked by `test_mode3_last_edge_at_deselect` and `SPIM_WIRE_CS_HOLD`. |
| `SPIM-ISSUE-036` | **CPHA=1 was wrong on the wire** (found 17 Dec 2026 while fixing 034/035). Each bit was valid at the leading edge, not the trailing edge where a CPHA=1 slave samples, so a mode-3 slave read every byte one bit early (`A5 3C` as `4A 78`); MISO was captured on the slave's launch edge. `SpiMonitor` sampled on the leading edge whatever CPHA was (mode 2 for CPOL=1) and so agreed with the RTL; firmware only uses mode 0. | Every bit retires on its period's trailing edge in both modes and MISO is captured there; MOSI changes on the leading edge in CPHA=1. `SpiMonitor` follows the standard CPHA definition, and `test_mode3` and the wire-timing tests now fail on the old RTL. |
| `SPIM-ISSUE-037` | **A data phase entered before its first byte reached the holding register sent `0x00` first and every byte one place late** (found 17 Dec 2026 by `test_first_phase_not_cmd`; present before the 034-036 fix). Always so for a data-only write, whose refill cannot start before START, and for a write whose bytes are pushed after the command phase. A one-byte transfer did not even stall and sent only the `0x00`. Every earlier test led with a command byte and pre-filled the FIFO. | The entry load is skipped while `tx_hold` is empty (`load_pending`) and done as soon as the byte arrives (`late_load`), with SCK stopped and CS_N low meanwhile; the divider restarts from that load (`sck_restart`), so the first bit still gets a half period of setup. |
| `SPIM-ISSUE-038` | **An address-first descriptor (no command phase) sent `0x00` as its first address byte** (found with 037). `addr_shift` is aligned on the same clock edge as the entry load reads it. | Entered from IDLE, the first address byte is taken from `ADDR` directly. |
| `SPIM-ISSUE-039` | **`UNDERRUN` was set by every write of three or more bytes**, with the FIFO full: `tx_underrun` was the stall, which is high for the two-cycle refill of `tx_hold` after each byte load. | `tx_underrun` now also requires the TX FIFO empty with no read in flight. `test_first_phase_not_cmd` checks that queued writes leave it clear and that a write that waited for its bytes sets it. |
| `SPIM-ISSUE-040` | **A CMD or CTRL store in the cycle after START rewrote the transfer that was starting** (found 17 Dec 2026 by the formal harness, then reproduced in simulation). START is registered, so for one cycle the core is still idle and the busy check (`spi_busy`) let the store land. Two back-to-back CMD stores sent the first descriptor's opcode followed by the second's address and data phases; a CTRL store there changed the mode or divider under a starting transfer. A STATUS read in that cycle also reported not BUSY, so a poll right after START could exit before the transfer ran. | `xfer_busy = spi_busy \|\| spi_start` drives STATUS.BUSY and the CTRL/CMD refusal. `test_cmd_store_behind_start` (fails on the old logic: `A1` then 8 more bytes) and the formal property `SPIM_DESC_STABLE` (fails at step 11 on the old logic). |
| `SPIM-ISSUE-041` | **A read lost a TX byte queued for a later write, and that write then hung** (found 17 Dec 2026 in review). After a write, `tx_hold` keeps prefetching from the TX FIFO, so a byte pushed for the next write sits there; a read data phase consumed it on entry (`data_load` was not gated on direction). The next write then stalled forever with `CS_N` low, waiting for a byte that was already gone. | `data_load` only in write data phases. `test_read_keeps_queued_tx_byte` (hangs on the old logic). |
| `SPIM-ISSUE-026` | Dead `CLK_DIV_BITS`/`SPI_DATA_W` localparams | Removed. |
| `SPIM-ISSUE-027` | **A back-to-back `DATA` store was silently dropped**, losing that byte. `push_start` was gated on `!push_active`, and `push_active` only clears the cycle *after* the last lane drains — so a store landing in that window never latched, and its byte never reached the FIFO. Byte-at-a-time pushes (three stores of one byte) put `0xDE 0x00` on the wire and hung `test_spi_write`, `test_fast_write`, `test_tx_fifo_stall`. | `push_start` is now gated on `!(\|push_pending)` — the lanes actually outstanding, which is already zero on the cycle the next store lands. |
| `SPIM-ISSUE-029` | **The split interrupt bits were declared but dead.** `int_underflow`/`int_overflow` and `ie_underflow`/`ie_overflow` existed and were reset, but nothing set them, they were absent from the `IRQ_STATUS`/`IRQ_EN` readback (28'b0 + 4 bits), had no W1C path and were missing from the `irq` equation — Verilator flagged all four as unused. The AHB access errors still landed on the wire-event bits, so the split was nominal only. | Both AHB errors now set their own bit: an empty-RX read sets `UNDERFLOW`, a full-TX write sets `OVERFLOW`. Readback widened to 6 bits, W1C and `IRQ_EN` extended to bits 4/5, and all four sources added to `irq`. Covered by `test_irq_status_w1c` and `test_tx_overrun`, which now also assert the wire-event bit stays clear. |
| `SPIM-ISSUE-030` | **A multi-lane `DATA` store did not stall the bus.** The comment on the multi-byte push claimed "the AHB transfer is stalled with `HREADYOUT` until they drain", but `HREADYOUT` was `~err_req` — only the error response ever pulled it low. The lanes were instead latched and drained in the background, which put the right bytes on the wire but left the described flow control unimplemented, and dropped lanes on a full FIFO with no back-pressure. | `push_stall` now holds `HREADYOUT` low while more than one lane is outstanding, and the AHB pipeline register is frozen for the duration so the next transfer's address phase cannot overwrite a stalled data phase. Specified as `GRPR-SPIM-024`; covered by `test_word_push_wait_states` and `test_byte_push_is_zero_wait`. |
| `SPIM-ISSUE-031` | **First attempt at that stall broke 8 of 23 tests** — same root cause as `SPIM-ISSUE-027`, one level along. `push_stall` was written as `(\|push_pending) && !tx_full`, but `push_pending` is a *register*: on the cycle the store lands it is still zero, so no stall was asserted then, and `HREADYOUT` instead went low one cycle later — against the *following* transfer. Since a push is always followed by the CMD write, it swallowed CMD and the transfer never started (empty MOSI stream, `BUSY` never clearing). | The stall is computed from `push_next`, a combinational view of the lanes outstanding *after* this cycle retires, so it asserts in the same cycle the store lands. The lesson from `-027` restated: anything qualifying an AHB data phase must be combinational in that phase, never a register sampled from it. |
| `SPIM-ISSUE-032` | **A `DATA` store that met a full TX FIFO left its lanes behind** (GitHub #45). The store completed with `OVERFLOW` set, but when the FIFO was full on the store's first cycle the lanes stayed in `push_pending` and were pushed once the SPI side freed a slot, so bytes firmware was told were lost still went out on the wire. While they drained, `push_stall` held `HREADYOUT` low against whatever transfer came next, IDLE included (AHB-Lite 3.2). A sweep also found an offset where two of a word's lanes were lost with `OVERFLOW` clear. | Every lane is now pushed inside the store's own data phase, straight from `HWDATA`, which the master holds through wait states. When the store completes, each lane is in the FIFO or dropped with `OVERFLOW` set; nothing is pushed later, and only a `DATA` store in its data phase can stall. `push_pending`/`push_data`/`push_active` are gone. Covered by `test_word_push_meets_full_fifo`, which sweeps the store across every offset while the FIFO drains. |
| `SPIM-ISSUE-033` | **Byte and halfword writes to `CTRL` and `CMD` clobbered other fields** (the UART L1 bug, in this block). Both registers were gated on byte lane 0 and loaded every field from `HWDATA`, so a byte write to `CTRL+0` took `CLKDIV` and the interrupt enables from the unselected lanes, and a write that missed lane 0 (e.g. a halfword to `CTRL+2`) did nothing. Found 2026-12-15. | Each field loads only from its own lane; `CMD` fields that straddle lanes (`OPCODE`, `DUMMY`, `DATA_LEN`) take each bit from its own lane, `START` acts only with lane 0 and the flushes only with lane 3. A `CTRL` or `CMD` write while BUSY is refused with `CFG_ERR` whichever lanes it covers. Firmware uses word writes, so it was not hit. Covered by `test_ctrl_cmd_byte_lane_isolation` (job 10400). |
| `SPIM-ISSUE-028` | **`push_tx` in the TB pushed with word stores.** A 32-bit store of one byte strobes all four byte lanes, so the DATA register correctly queued that byte plus three zeros (the 1–4 byte behaviour the spec's `DATA` row calls for). The RTL was right and the testbench was wrong. | `hw/tb/spi_m/test_spi_m.py`'s `push_tx` now uses `HSIZE_BYTE`. |

Also fixed, and not previously listed: `ahb_spi_m.sv` did not elaborate
cleanly — `ctrl_enable` was an undeclared implicit net, `spi_m_core`'s `.addr()`
was left unconnected, `cmd_en` was undriven, and `spi_start_rise_p` was
assigned from the malformed expression `& ~spi_start_r`.

### Outstanding

| ID | Issue | Affects |
|---|---|---|
| `SPIM-ISSUE-020` | **The register block aliases every 32 bytes** across its 4 KiB window — only `HADDR[4:2]` is decoded. Harmless today, but it should be a stated decision rather than an accident. | Register map |
| `SPIM-ISSUE-021` | **Reserved-offset reads and writes now both error**, which resolves the old asymmetry — but the behaviour is still not stated in the spec. | `GRPR-SPIM-001` |
| `SPIM-ISSUE-023` | **The shift-register width is not actually configurable.** `DATA_WIDTH` exists as a parameter, but `ahb_spi_m` hardcodes `.DATA_WIDTH(8)` and `spi_m_tx` still contains fixed 32-bit address slices. No other width will elaborate correctly. | `GRPR-SPIM-011` |

### Specification defects and gaps

Resolved in this round:

| ID | Resolution |
|---|---|
| `SPIM-SPEC-001` | The AHB access errors are split onto their own bits — `UNDERFLOW` (4) for an empty-RX read and `OVERFLOW` (5) for a full-TX write — leaving `UNDERRUN` (1) and `OVERRUN` (2) as the in-transfer wire events. All four are independently enabled and W1C-cleared. See `SPIM-ISSUE-029` for the RTL that was missing. |
| `SPIM-SPEC-007` | Reset mid-transfer is now specified: the transaction is **dropped**, not resumed or replayed (`GRPR-SPIM-021`). `CTRL.ENABLE` is specified as *not* aborting an in-flight transfer — a `CTRL` write while BUSY is rejected with `CFG_ERR`, so a started transaction always completes (`GRPR-SPIM-022`). Reset is the only abort mechanism, by decision. |
| `SPIM-SPEC-010` | Duplicate requirement IDs removed. The SPI Transactions requirements that reused `GRPR-SPIM-014`/`-016`/`-017` are now `-018`/`-019`/`-020`, plus the two new `-021`/`-022`; the `FIFO_DEPTH` requirement that collided on `-017` is now `-023`. `GRPR-SPIM-016` is left to the mode restriction alone. |
| `SPIM-SPEC-011` | `GRPR-SPIM-003` states the transmit port as MOSI. The CDC section's claim that MISO is "sampled on the rising bus clock edge" is corrected to the SCK sampling edge, which is what `hw/rtl/spi_m/spi_m_rx.sv` actually does (`shift_bit = rx_active && sck_sample`). |

Still open — see the Open Items section of the specification:

| ID | Item |
|---|---|
| `SPIM-SPEC-003` | FIFO depth is fixed at 4 by `FIFO_DEPTH`, but is still not stated as a requirement. |
| `SPIM-SPEC-012` | Register naming is inconsistent between the map, the section headings and the interrupt equation. |

### Test coverage

`hw/tb/spi_m/test_spi_m.py` — 23 directed tests, all passing:

* **Registers** — reset values, `CTRL`/`CMD` field placement, `START` reads 0,
  `ADDR` byte strobes, `IRQ_STATUS` W1C, TX overrun, illegal-mode and
  read-only-write ERROR responses, `CFG_ERR` on START-while-busy.
* **Transactions** — `SPI_WRITE`, `FAST_WRITE`, `SPI_READ`, `FAST_READ` checked
  against the expected MOSI byte stream and SCK cycle count; mode 3;
  command-only transfers; all four `ADDR_BYTES` widths; the `CLKDIV` ratio;
  the TX-FIFO stall path; FIFO flush; and the `irq` output.
* **Abort semantics** — `test_reset_mid_transfer_drops` (a reset mid-transfer
  drops the transaction and does not replay it, `GRPR-SPIM-021`) and
  `test_disable_mid_transfer_completes` (clearing `CTRL.ENABLE` while BUSY is
  rejected with `CFG_ERR` and the transfer still completes, `GRPR-SPIM-022`).

`hw/tb/spi_m/spi_m_utils.py` holds the register-field helpers and the
wire-level `SpiMonitor`, which decodes MOSI and drives MISO on the CPOL/CPHA-
correct edges. The monitor is what gives these tests their value: every
functional defect above showed up as a wrong byte, a wrong bit count or a wrong
number of SCK cycles, none of which is visible from the register interface.
