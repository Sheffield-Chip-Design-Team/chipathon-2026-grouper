---
title: "SoC verification plan"
---

This plan covers the [SoC specification](spec.md): boot, the memory map, the CPU-only reset, interrupts, debug, pads and
sign-off. Block behaviour is verified by each block's own plan; the [verification overview](../verification/index.md)
describes the four kinds of evidence and the CI matrix.

**Status** says what has actually been run:

- *Pass (CI)*: the named leg of `.github/sim-ci-targets.yaml` passed in regression job 10393 (2026-12-15, on
  `2b1fee7`, which includes the fixes `052a550` and `62d516d`). The two legs that cannot build on the cluster for lack
  of `lz4.h` passed in rerun job 10388.
- *Pass (formal)*: formal job 10391 (2026-12-15, `work/hz-formal` at `28dc2f7`, on the fixed RTL), where every task
  passed.
- *Pass (GLS)*: from the [Hazard3 verification report](#evidence) of 2026-12-15, on a netlist that predates the
  fixes.
- *Planned*: the item is defined but no test implements it yet.
- *Rerun needed*: the test exists and last failed or ran on older RTL; it has not been run since the fix.

## Testbenches

| Bench | Where | What it drives |
| --- | --- | --- |
| Firmware tests | `hw/tb/top/test_soc.py`, `sw/tests/*.c` | The full SoC with self-checking firmware preloaded into RAM; Python models on the pads (UART, PSRAM, GPIO loopback). One CI leg per firmware test (`sw_*`). |
| Boot and JTAG | `hw/tb/top/test_hazard3.py` | The real boot path: UART load with `W`, read back with `R`, `B`, then halt and inspect the CPU over JTAG. CI leg `hazard3_jtag`. |
| SystemVerilog top | `hw/tb/top/grouper_soc_tb.sv` | Boots the default `main.c`, which prints `Bye!`. CI leg `grouper_soc_tb_top`. |
| Gate level | `hw/tb/top/run_chip_core_gl.py` | The signed-off `chip_core` netlist, zero delay, with flops initialised to 0, 1 and random. |
| Formal | `hw/formal/` on `work/hz-formal` | SymbiYosys: AHB-Lite protocol checker on every port, reference models for `cpu_ss`, `periph_ss`, the fabric and GPIO. |

## Verification items

| Verification Item | Type | Description | Req ID | Test / Component | Status |
| --- | --- | --- | --- | --- | --- |
| []{#V-SOC-STM-001}`V-SOC-STM-001` | Stimulus | Release the chip reset and let the CPU run from the reset vector | [`GRPR-SOC-001`](spec.md#GRPR-SOC-001) | every top-level bench | Pass (CI) |
| []{#V-SOC-CHK-001}`V-SOC-CHK-001` | Check | The first output is the boot ROM's `hi\n` banner, so the CPU started in ROM at `0x0` | [`GRPR-SOC-001`](spec.md#GRPR-SOC-001) | `hazard3_jtag`; GLS `test_boot_greeting` | Pass (CI), Pass (GLS) |
| []{#V-SOC-STM-002}`V-SOC-STM-002` | Stimulus | Load a program image into RAM over the UART with the `W` command | [`GRPR-SOC-002`](spec.md#GRPR-SOC-002) | `hazard3_jtag` | Pass (CI) |
| []{#V-SOC-CHK-002}`V-SOC-CHK-002` | Check | `R` reads the loaded words back unchanged | [`GRPR-SOC-002`](spec.md#GRPR-SOC-002) | `hazard3_jtag` ("RAM read-back differs") | Pass (CI) |
| []{#V-SOC-STM-003}`V-SOC-STM-003` | Stimulus | Send `B`: the ROM stores 1 to `0x7fff_fffc` | [`GRPR-SOC-031`](spec.md#GRPR-SOC-031) | `hazard3_jtag` | Pass (CI) |
| []{#V-SOC-CHK-003}`V-SOC-CHK-003` | Check | After `B` the loaded program runs from `0x0`, so ROM and RAM have swapped; the bank-switch decode is exactly `0x6000_0000`–`0x7fff_ffff` | [`GRPR-SOC-031`](spec.md#GRPR-SOC-031), [`GRPR-SOC-004`](spec.md#GRPR-SOC-004) | `hazard3_jtag`; formal `cpu … cover` and the "bank switch decoded too wide" mutant | Pass (CI), Pass (formal) |
| []{#V-SOC-CHK-004}`V-SOC-CHK-004` | Check | The program loaded over UART completes its memory and trap checks and prints `OK` | [`GRPR-SOC-004`](spec.md#GRPR-SOC-004) | `hazard3_jtag` | Pass (CI) |
| []{#V-SOC-STM-004}`V-SOC-STM-004` | Stimulus | Firmware reads and writes an APS6404L PSRAM through the SPI master and through the QSPI controller | [`GRPR-SOC-005`](spec.md#GRPR-SOC-005) | `sw_spi_m`, `sw_qspi` | Pass (CI) |
| []{#V-SOC-CHK-005}`V-SOC-CHK-005` | Check | The data read back from the PSRAM model matches what firmware wrote | [`GRPR-SOC-005`](spec.md#GRPR-SOC-005) | `sw_spi_m`, `sw_qspi` | Pass (CI) |
| []{#V-SOC-STM-005}`V-SOC-STM-005` | Stimulus | Access the low, middle and high address of every region in the map, and every gap | [`GRPR-SOC-006`](spec.md#GRPR-SOC-006) | planned firmware test | Planned |
| []{#V-SOC-COV-001}`V-SOC-COV-001` | Coverage | Every region and every unmapped gap hit at least once | [`GRPR-SOC-006`](spec.md#GRPR-SOC-006) | planned | Planned |
| []{#V-SOC-CHK-006}`V-SOC-CHK-006` | Check | `cpu_ss`'s bus port obeys AHB-Lite as a manager, and the debug module's system-bus reads go through it | [`GRPR-SOC-007`](spec.md#GRPR-SOC-007) | formal `cpu … no_reset` (BMC 20); `hazard3_jtag` system-bus read | Pass (formal, bounded), Pass (CI) |
| []{#V-SOC-CHK-007}`V-SOC-CHK-007` | Check | ROM and RAM are served inside `cpu_ss`; a RAM read straight after a RAM write waits one cycle and returns the right data | [`GRPR-SOC-008`](spec.md#GRPR-SOC-008) | formal `cpu …` (the "RAM collide wait removed" mutant is caught); GLS `test_ram_roundtrip`, `test_ram_banks` | Pass (formal), Pass (GLS) |
| []{#V-SOC-STM-006}`V-SOC-STM-006` | Stimulus | Back-to-back and interleaved transfers to every peripheral | [`GRPR-SOC-009`](spec.md#GRPR-SOC-009) | formal `soc … soc_waived` (whole `periph_ss`, free manager) | Pass (formal, bounded) |
| []{#V-SOC-CHK-008}`V-SOC-CHK-008` | Check | The fabric routes each transfer to the right subordinate and returns its response, against a reference decoder | [`GRPR-SOC-009`](spec.md#GRPR-SOC-009) | formal `interconnect … ship`, `ship_mapped` (unbounded proofs) | Pass (formal) |
| []{#V-SOC-CHK-016}`V-SOC-CHK-016` | Check | The whole `periph_ss` under a free AHB manager, with the SPI master included | [`GRPR-SOC-009`](spec.md#GRPR-SOC-009) | formal `soc … soc`, `soc … bmc` | Pass (formal, bounded): failed on issue #45 before `052a550` |
| []{#V-SOC-CHK-010}`V-SOC-CHK-010` | Check | The design meets setup and hold at 10 MHz in all three sign-off corners | [`GRPR-SOC-011`](spec.md#GRPR-SOC-011), [`GRPR-SOC-040`](spec.md#GRPR-SOC-040) | sign-off run `ace_hz_int_signoff` (taped out), re-checked on the cluster tools | Pass |
| []{#V-SOC-STM-007}`V-SOC-STM-007` | Stimulus | Assert the chip reset at several points of a running program (idle, mid-transfer, mid-boot) | [`GRPR-SOC-012`](spec.md#GRPR-SOC-012) | planned | Planned |
| []{#V-SOC-CHK-011}`V-SOC-CHK-011` | Check | After reset the pads and registers take their reset values, with flops initialised to 0, 1 or random | [`GRPR-SOC-012`](spec.md#GRPR-SOC-012) | GLS `test_reset_pad_controls` in all three init modes | Pass (GLS) |
| []{#V-SOC-CHK-012}`V-SOC-CHK-012` | Check | A SPI master word store issued straight after the bank-switch store reaches the PSRAM intact: the CPU reset waits for that data phase | [`GRPR-SOC-032`](spec.md#GRPR-SOC-032) | `sw_reset_inflight` (`test_reset_inflight.c`); see [the waveforms](../blocks/cpu_ss/index.md#reset-waits-for-the-bus) | Pass (CI); fails on the old RTL (job 10386) |
| []{#V-SOC-CHK-013}`V-SOC-CHK-013` | Check | `cpu_ss` keeps AHB-Lite rules across debug and bank-switch resets | [`GRPR-SOC-032`](spec.md#GRPR-SOC-032) | formal `cpu … full`, `cpu … no_dm_reset` | Pass (formal, bounded): failed on issue #44 before `052a550`/`62d516d` |
| []{#V-SOC-CHK-014}`V-SOC-CHK-014` | Check | A ROM read past the image returns 0, and a ROM write changes nothing | [`GRPR-SOC-033`](spec.md#GRPR-SOC-033) | `sw_rom_oob` (`test_rom_oob.c`): CRC of the whole 1 KiB window after attempted writes, against `boot.hex` padded with zeros | Pass (CI) |
| []{#V-SOC-CHK-015}`V-SOC-CHK-015` | Check | An unmapped peripheral address gets the two-cycle ERROR response | [`GRPR-SOC-034`](spec.md#GRPR-SOC-034) | formal `interconnect … ship` (#32 fix confirmed) | Pass (formal) |
| []{#V-SOC-CHK-017}`V-SOC-CHK-017` | Check | A pad input reaches `GPIO_IN` two clocks later when synchronised, and directly when bypassed | [`GRPR-SOC-035`](spec.md#GRPR-SOC-035) | planned | Planned |
| []{#V-SOC-STM-008}`V-SOC-STM-008` | Stimulus | Receive UART bytes and a framing error with each `meiea` enable set and clear | [`GRPR-SOC-036`](spec.md#GRPR-SOC-036) | `sw_uart_irq` | Pass (CI) |
| []{#V-SOC-CHK-018}`V-SOC-CHK-018` | Check | The handler runs once per pending source, and only for enabled sources | [`GRPR-SOC-036`](spec.md#GRPR-SOC-036) | `sw_uart_irq` | Pass (CI) |
| []{#V-SOC-CHK-026}`V-SOC-CHK-026` | Check | All seven interrupt sources raised at once: nothing fires until both enables are set, then each reaches its own handler in order | [`GRPR-SOC-036`](spec.md#GRPR-SOC-036) | `sw_irq_sources` | Pass (CI) |
| []{#V-SOC-CHK-019}`V-SOC-CHK-019` | Check | Over JTAG: IDCODE reads `0x67`; halt; read `x13` with an abstract command; read RAM with system bus access; resume | [`GRPR-SOC-037`](spec.md#GRPR-SOC-037) | `hazard3_jtag` | Pass (CI) |
| []{#V-SOC-CHK-020}`V-SOC-CHK-020` | Check | Over JTAG: hart reset, `ndmreset`, single step and both hardware triggers | [`GRPR-SOC-037`](spec.md#GRPR-SOC-037) | `hazard3_jtag`: `hazard3_debug_resets`, `hazard3_dmihardreset` | Partial: hart reset, `ndmreset` and `dmihardreset` pass (CI); single step and triggers planned |
| []{#V-SOC-CHK-021}`V-SOC-CHK-021` | Check | The 30 signal and power pads match the organisers' pad frame | [`GRPR-SOC-015`](spec.md#GRPR-SOC-015) | the organisers' `project-def-A12/ACE` DEF, compared with the placeholder | Pass: identical, 240/240 pins |
| []{#V-SOC-CHK-022}`V-SOC-CHK-022` | Check | `GPIO_OUT`, `GPIO_OE`, `GPIO_ALTSEL`, `GPIO_IE` and `GPIO_RO_MASK` read 0 after reset, and the pads are not driven | [`GRPR-SOC-038`](spec.md#GRPR-SOC-038) | `sw_gpio_regs`; GLS `test_reset_pad_controls` | Pass (CI), Pass (GLS) |
| []{#V-SOC-CHK-023}`V-SOC-CHK-023` | Check | The fixed pad controls of `uart_tx`, `jtag_*`, `clk`, `rst_n` and `uart_rx` after reset, and `uart_tx` idles high | [`GRPR-SOC-039`](spec.md#GRPR-SOC-039) | GLS `test_reset_pad_controls` | Pass (GLS) |
| []{#V-SOC-CHK-024}`V-SOC-CHK-024` | Check | The layout is built with the GF180MCU PDK and passes its DRC, LVS and antenna decks | [`GRPR-SOC-013`](spec.md#GRPR-SOC-013), [`GRPR-SOC-040`](spec.md#GRPR-SOC-040) | sign-off run `ace_hz_int_signoff` (taped out), re-checked on the cluster tools | Pass |
| []{#V-SOC-CHK-025}`V-SOC-CHK-025` | Check | All eight macros hold distinct data: each bank and each byte lane written and read back | [`GRPR-SOC-014`](spec.md#GRPR-SOC-014) | GLS `test_ram_banks` | Pass (GLS) |

## Evidence

- **CI regression:** job 10387 ran every leg of `.github/sim-ci-targets.yaml` plus `sw_reset_inflight`. All passed
  except `ahb_uart_mdv` (marked `fail_ok`) and two legs that could not build for lack of `lz4.h` on the cluster:
  `ahb_qspi_directed` and `grouper_soc_tb_top`. Job 10388 reran those two with VCD tracing, and both passed.
- **Before and after:** job 10386 ran the two new tests on the RTL before `052a550`, and both failed as expected:
  `sw_reset_inflight` read back `0` instead of `0xddccbbaa`, and `test_word_push_meets_full_fifo` saw OVERFLOW clear
  with only 2 of 4 bytes sent.
- **Formal, riscv-formal, sign-off and GLS:** `reports/hz_verification_15_12_2026.md` on branch `work/hz-formal`. That
  report ran on `033a309`, before the #44, #45 and #53 fixes. Its formal results are superseded by job 10391, which
  ran every task on the fixed RTL; its GLS results still stand for the old netlist only.

## Open items

- Rerun the gate-level suite on a netlist synthesised with `052a550` and `62d516d`. The signed-off netlist predates
  the fixes.
- No SDF-timed gate-level simulation has been run.
- The planned items above have no test yet: the address sweep, chip reset under load, GPIO synchroniser latency,
  and single step and hardware triggers over JTAG.
