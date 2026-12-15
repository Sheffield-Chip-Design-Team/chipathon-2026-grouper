# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

GrouperSoC is an entry for the 2026 Chipathon — an open-source chip design event where teams design blocks that are integrated onto a shared GF180MCU die and fabricated by wafer.space.

The SoC is a `picorv32` (RV32EMC) CPU with an AHB-Lite bus fabric and a set of AHB peripherals. Status of the five peripheral blocks:

| Block | RTL | Block-level TB | Wired into `periph_ss` |
|---|---|---|---|
| UART | `hw/rtl/uart/` | `hw/tb/uart/`, `hw/dv/ahb_uart/` | yes |
| GPIO Mux | `hw/rtl/gpio/` (+ `hw/rtl/io_ss.sv`) | `hw/tb/gpio/` | yes (inside `io_ss`) |
| SPI Slave | `hw/rtl/spi_s/` | `hw/tb/spi_s/` | yes |
| SPI Master | `hw/rtl/spi_m/` | `hw/tb/spi_m/` (18/21 pass — see `spi_m_bugs.md`) | yes |
| QSPI | `hw/rtl/qspi/` | `hw/tb/qspi/` | yes |

Both SPI Master and QSPI are now wired into `periph_ss`; no fabric slot holds a stub any more. The SPI Master's pads reach GPIO pins 4–7 through `io_ss`, and `sw/tests/test_spi_m.c` drives it at the top level against an APS6404L PSRAM model (`hw/tb/models/aps6404l.py`) — the `sw_spi_m` CI leg. Its block-level TB still has three real failures; see `hw/rtl/spi_m/spi_m_bugs.md` (`SPIM-ISSUE-027`).

CPU memory is planned as a unified 4 KiB SRAM built from four `gf180mcu_ocd_ip_sram__sram1024x8m8wm1` macros (1024 × 8-bit words each, with byte/bit write enables) — see `ip/gf180mcu_ocd_ip_sram/` (vendored as a git submodule). **This is not yet integrated.** `hw/rtl/memory/ram_ss.sv` and `hw/pd/wrappers/sram1024x8_wrapper.sv` exist but are instantiated nowhere; `hw/rtl/memory/ahb_ram.sv` is still a behavioural `logic [] memory []` array, so the current hardened netlist implements RAM as a flop array. See "Outstanding RAM work" below.

**Current hardened build (2026-12-07, timing closed at 10 MHz) is reduced: `GROUPER_LITE`** (`librelane/classic/config_slim.yaml`, `pnr_slim.sh`). QSPI, SPI Slave, the external window and the debug unit are removed; debug is limited to the UART boot ROM. The table above describes the full RTL, which still builds without the define. See `librelane/classic/results/slim_lite_10MHz_07_12_26/NOTES.md`. `final/` now holds the same lite build in the 1620×1620 ACE slot with the `GF180_ICG` clock gate (`config_ace_lite.yaml`, job 9735, signoff clean except max slew): see `reports/ace_lite_icg_08_12_2026/NOTES.md`. Keep `SYNTH_ABC_DFF: false` (it miscompiles picorv32) and run gate-level sim with `hw/pd/gl/gls_job.sh` after synthesis changes.

### Branch `hz/ace-8k` (overrides the rest of this file where they differ)

The CPU is **Hazard3** (RV32EMC, debug module + JTAG DTM), not picorv32. RAM is
8 KiB on eight SRAM macros. The SPI slave and the picorv32 debug unit are not in
the SoC (their sources and block tests remain). GPIO is 20 pads: SPI master on
4-7, QSPI on 8-14, the rest plain GPIO; every GPIO register resets to 0, so
firmware selects alternate functions itself.

- Interrupts: the two UART sources are level signals into Hazard3's `irq[1:0]`,
  enabled per source through the `meiea` CSR (`set_irq_mask()`). Traps enter
  `sw/src/irq_vec_rv32e.S` on the current stack. There is no timer interrupt.
- Counters come out of reset stopped; `start_irq_rv32e.S` clears `mcountinhibit`.
- PnR: `librelane/classic/pnr_slim.sh config_ace_hz.yaml ace_hz` (ACE slot). The
  pin template is a placeholder from `hw/pd/integration/A12/make_ace_hz_def.py`;
  the organisers' 30-pad DEF has to replace it before submission.
- Sim: the `hazard3` target of `grouper_soc_directed` boots over UART, then halts
  and inspects the CPU over JTAG.

## Commands

Simulation is FuseSoC + Verilator (RTL) and cocotb + Icarus (chip-level / GL). Physical design is LibreLane via Nix.

```bash
# one-time environment setup
python3.12 -m venv .env          # 3.12+; 3.13 is the max for fusesoc + cocotb
source .env/bin/activate
pip install -e .                 # deps are pinned in pyproject.toml

# fetch IP submodules (ip/picorv32, ip/gf180mcu_ocd_ip_sram)
git submodule update --init --recursive

# register this repo with fusesoc; it scans recursively, so ip/picorv32/picorv32.core
# is found without a library entry of its own
fusesoc library add grouper_soc .
```

`--no-export` keeps sources in place instead of copying them into the work root, so paths in error messages point at the real files.

```bash
# lint the whole SoC (seconds; catches an unelaboratable block before a slow leg)
fusesoc run --no-export --target=lint sharc:soc_ip:grouper_soc

# top level, SystemVerilog TB - ROM bootloader boots a RAM-linked sw/src/main.c
# (preloaded into the SRAM macros), prints "Bye!"
fusesoc run --no-export --target=tb_top sharc:soc_ip:grouper_soc_tb

# top level, cocotb TB - same SoC driven from hw/tb/top/test_soc.py
fusesoc run --no-export sharc:soc_ip:grouper_soc_directed

# pick a firmware top level from sw/tests (build_fw.sh --list shows them)
FW_TEST=gpio_regs fusesoc run --no-export sharc:soc_ip:grouper_soc_directed
```

`grouper_soc` is **RTL-only** (`default`, `lint`). The testbenches are separate cores: `sharc:soc_ip:grouper_soc_tb` (`hw/tb/top/grouper_soc_tb.core` — `tb_top`, `tb_top_debug`, `tb_top_trace`) and `sharc:soc_ip:grouper_soc_directed` (`hw/tb/top/grouper_soc_directed.core` — `default`, `debug`, `trace`).

The `debug`/`trace` tiers set `DEBUG_PERIPH=true`, which instantiates a **ninth** AHB slave (`ahb_debug`). That is not the configuration that tapes out — use plain `tb_top`/`default` for the 8-slave shipping fabric. `debug` also needs firmware built with `-DDEBUG` (`FW_DEBUG=1`, which those targets set), otherwise `debug()`/`debug_str()` compile to no-ops. `tb_top_debug`/`tb_top_trace` still link for ROM, so their firmware does not fit the 1 KiB ROM. The `debug_bring_up` CI leg (target `debug_unit`) is commented out for now.

### Block-level tests

Each peripheral has a lint target on its RTL core and, where it exists, a cocotb suite in its own core:

```bash
fusesoc run ahb_uart_directed        # sharc:comms_ip:ahb_uart_directed
fusesoc run ahb_uart_pyuvm           # sharc:comms_ip:ahb_uart_pyuvm  (pyuvm)
fusesoc run ahb_gpio_ctrl_directed
fusesoc run ahb_qspi_directed
fusesoc run ahb_spi_s_directed
```

`.github/sim-ci-targets.yaml` is the authoritative matrix — it lists every core/target CI runs and which legs are `fail_ok: true` (currently `ahb_uart_mdv` and `ahb_spi_s_directed`). Add a new block's legs there.

`hw/dv/` holds the pyuvm layer: reusable UVCs (`hw/dv/uvc/{ahb3lite,uart,gpio}`) and the `hw/dv/ahb_uart/` suite. `hw/tb/` holds the lighter directed cocotb tests plus shared helpers in `hw/tb/tb_utils/`.

### Firmware

Firmware images consumed by the ROM (`hw/rtl/memory/ahb_rom.sv`, default `code.hex`/`code.vmem`, overridable via `` `PROG_FILE_HEX``/`` `PROG_FILE_VMEM` `` defines) live in `sw/`. `sw/scripts/build_fw.sh` rebuilds them; `sw/scripts/build_rom_boot.sh` builds the separate 64-byte dry-run boot ROM in `sw/dry_run/`.

Anything at the top level runs `build_fw.sh` as a pre-build hook, so it needs a bare-metal RISC-V GCC on `PATH` supporting `-march=rv32emc -mabi=ilp32e`. Default prefix `riscv64-unknown-elf-`, override with `CROSS`. Lint and block-level targets need no toolchain.

#### The 4 KiB RAM budget for `sw/tests`

The CI software legs run the `default` target, which links a **RAM-resident**
image (`sw/boot/ram.ld`): code, rodata, data, bss *and* the stack share one
4 KiB region. That is the binding constraint on anything in `sw/tests`, and it
is much tighter than it looks, because the fixed cost is most of it:

| | bytes |
|---|---|
| library + startup + `g_test_*` harness (mostly the `printf` formatter, ~1.2 KiB) | ~2330 |
| `.irq` — `irq_regs` (48) + IRQ stack (384) | 432 |
| main stack — measured worst case is ~250 (`g_check_eq_str` → `printf` → `g_vfprintf` → `emit_num`) | ≥320 |
| **left for the test itself** | **~1000** |

So a test file gets roughly **1 KiB** of its own code and rodata. Each
`G_CHECK*` costs ~75 bytes — the call site plus the stringified expression in
rodata — so ~13 checks is a full image. When one stops fitting, the linker
says `region 'RAM' overflowed by N bytes`; split it into two more specific
tests and give each its own CI leg rather than trimming checks.

To check a test without running a simulation:

```bash
FW_TEST=<name> ./sw/scripts/build_fw.sh --link ram --baud 625000 --no-disasm
grep -E '_eirq|_estack' sw/build/firmware.map     # stack = _estack - _eirq
```


### Physical design

`nix-shell` in the repo root gives a shell with the `leo/gf180mcu` branch of LibreLane (OpenROAD is compiled locally on first use and cached).

```bash
make clone-pdk       # fetches wafer-space/gf180mcu into ./gf180mcu (not present by default)
make classic         # chip_core macro, CONFIG=config_slim.yaml (default) | config_ace2.yaml | config.yaml
make classic-synth / classic-openroad / classic-klayout
make lint / tb-top / sim-soc FW_TEST=... / test-block BLOCK=... / test-blocks   # fusesoc
make chip            # padring (chip_top) flow, SLOT=1x1; synthesis verified, PnR not yet run
make sim / sim-gl    # cocotb/chip_top_tb.py against RTL / the netlist in final/
```

> `make classic` goes through `librelane/classic/pnr_slim.sh` (synthesis, ICG fix-ups, PnR); don't call `librelane` on those configs directly. `make chip` saves to `final_chip/`, not `final/`.

`cocotb/chip_top_tb.py` is still the unmodified wafer.space template: it runs a counter test, sources `../src/chip_top.sv` (this repo's equivalents are in `hw/pd/`), and pulls the PDK's `sram512x8m8wm1` model rather than the OCD `sram1024x8m8wm1` one. It needs rewriting before `make sim`/`sim-gl` means anything here.

## Architecture

```
grouper_soc_top          (clk, async_rst_n, uart_tx/rx, gpio_{in,out,oe,cs,sl,ie,pu,pd}[15:0])
  ├─ reset_controller        async-assert reset + clock gate -> clk_soc (see "Reset controller")
  ├─ gf180mcu_rst_buf_wrapper  u_glbl_rst_buf, named reset-tree root for the SDC -> rst_n_soc
  ├─ sync × NUM_GPIO         2-FF synchroniser per GPIO input (on clk_soc),
  │                          each bypassable via gpio_sync_en_n (a deliberate CDC opt-out)
  └─ digital_ss
       ├─ cpu_ss       picorv32 + native-memory-interface → AHB-Lite master bridge
       │               irq = {uart_rx_error_irq, uart_rx_irq}
       └─ periph_ss
            ├─ ahb_interconnect_ss   address decode + response mux, 8 slaves (9 with DEBUG_PERIPH);
            │                        buffers the ROM and RAM ports through ahb_conn_buff
            ├─ ahb_rom
            ├─ ahb_ram
            ├─ ahb_uart              wraps hw/rtl/uart/{uart,uart_tx,uart_rx,uart_clk_div}.sv
            ├─ io_ss                 pad control + ahb_gpio_ctrl
            ├─ ahb_spi_s
            ├─ ahb_qspi              pads via io_ss, GPIO 8-14
            ├─ ahb_spi_m             pads via io_ss, GPIO 4-7
            ├─ (ext periph slot)     brought out as digital_ss's ext_ahb_m_if_* ports,
            │                        tied off at grouper_soc_top
            └─ ahb_debug             DEBUG_PERIPH only
```

### Address map

Decode lives in `hw/rtl/ahb_interconnect_ss.sv` (~line 217). Contiguous 4 KiB windows from zero — **not** the old sparse `0x8000_0000`/`0x9000_0000` layout:

| Slot | Range | Size |
|---|---|---|
| ROM | `0x0000_0000`–`0x0000_1fff` | 8 KiB |
| RAM | `0x0000_2000`–`0x0000_2fff` | 4 KiB |
| UART | `0x0000_3000`–`0x0000_3fff` | 4 KiB |
| GPIO CTRL | `0x0000_4000`–`0x0000_4fff` | 4 KiB |
| QSPI | `0x0000_5000`–`0x0000_5fff` | 4 KiB |
| SPI Master | `0x0000_6000`–`0x0000_6fff` | 4 KiB |
| SPI Slave | `0x0000_7000`–`0x0000_7fff` | 4 KiB |
| External periph | `0x0001_0000`–`0x0001_ffff` | 64 KiB |
| Debug | `0xf000_2000`–`0xf000_2fff` | 4 KiB (`DEBUG_PERIPH` only) |

Adding a peripheral means a slave port on `ahb_interconnect_ss` (`SLOT_*` localparam + `hsel` case arm + port set) and an instance in `periph_ss`.

### Notes on specific blocks

- `cpu_ss` (`hw/rtl/cpu_ss.sv`) instantiates `picorv32` as **RV32EMC** — `ENABLE_REGS_16_31=0` (RV32E, x0–x15 only), `COMPRESSED_ISA=1`, `ENABLE_MUL`/`ENABLE_DIV`/`ENABLE_IRQ`/`ENABLE_IRQ_TIMER`, no barrel shifter, `PROGADDR_RESET=0x0`, `PROGADDR_IRQ=0x10`, no PCPI. The ISA choice is load-bearing for software: `build_fw.sh` builds `-march=rv32emc -mabi=ilp32e`, and `sw/src/irq_vec.S`/`start.S` skip the x16–x31 IRQ context save under `__riscv_e`. Building firmware `rv32i*` would emit registers the CPU does not have. `cpu_ss` hand-converts picorv32's native `mem_*`/`mem_la_*` interface into AHB-Lite; picorv32 is the sole master, so the fabric needs no arbitration.
- `periph_ss` (`hw/rtl/periph_ss.sv`) uses discrete `logic` bundles per slave, not the `ahb3lite_intf` interface. Inside `ahb_interconnect_ss` the ROM and RAM ports each get an `ahb_conn_buff`; every other slave is a direct assign off the shared `HADDR`/`HWDATA` with a per-slave `HSEL`.
- `hw/rtl/ahb3lite/` defines `ahb3lite_intf` and `ahb3lite_pkg` (transfer-type constants, byte-select helpers used by `ahb_ram`/`ahb_rom`). The interface itself is used by the DV UVCs rather than by `periph_ss`.
- `hw/rtl/common/` holds reusable building blocks (`clk_div`, `clk_gate`, `clk_out`, `sync`, `pulse_sync`, `small_sync_fifo`, `shift_reg`, `downcounter`) shared across peripherals.
- `ip/picorv32/` is the team's fork (`Sheffield-Chip-Design-Team/picorv32`), a submodule, and the single source of CPU RTL for **both** flows: FuseSoC resolves `yosys:cpu_ip:picorv32:1.0.0` from `ip/picorv32/picorv32.core` by recursive scan, and the LibreLane configs list `dir::../../ip/picorv32/picorv32.v` directly. Nothing under `librelane/` may reference `fusesoc_libraries/` — that is gitignored tool cache, so a path into it is unpinned and absent on a fresh clone.
- `hw/pd/` holds the physical-design wrappers: `grouper_soc_chip_core.sv`, `grouper_soc_chip_top.sv`, `slot_defines.svh`, `grouper_soc.sdc`, and `wrappers/sram1024x8_wrapper.sv`.
- `librelane/classic/` hardens `grouper_soc_chip_core` (macro flow; `config_slim.yaml` is 1675×1110, `config_ace2.yaml` is the 2235×2235 ACE2 slot with pins from `hw/pd/integration/A12/`; signs off at 3.3 V across `nom_tt_025C_3v30` / `min_ff_n40C_3v60` / `max_ss_125C_3v00`); `librelane/chip/` is the `chip_top` padring flow with per-slot configs. `final/` holds the last run's saved views (`nl`, `pnl`, `sdf`, `lib`, `spef`, `gds`, …).
- **The `DRY_RUN` define** (`librelane/classic/dry_run_config.yaml` only) builds a PnR-only variant that omits the SRAM macros entirely: `ahb_ram.sv` becomes counters on the address and data lines, `ahb_rom.sv` shrinks to 64 bytes holding the `sw/dry_run/rom_boot.S` stub, and `ahb_spi_s` is replaced by `ahb_stub_slave`. It characterises area/congestion/timing before the hardened RAM lands — it is not functional, and nothing in simulation should ever define it. That config carries its own `dry_run.sdc` (constraining `chip_core`'s ports, not `chip_top`'s `*_PAD` ones) and `dry_run_pdn_cfg.tcl` (no `sram_grid`).

### Outstanding RAM work

Three things block the macro RAM, in order:

1. **`ram_ss` is not instantiated.** Wire it into `ahb_ram` behind the `USE_MACRO_RAM` parameter and add `ram_ss.sv` to the `rtl` fileset in `grouper_soc.core`. `ram_ss` is four byte-lane macros of 1024 × 8 b, i.e. 1024 words × 32 b = 4 KiB, so `ahb_ram`'s default `MEM_WIDTH=11` (2 KiB) has to become 12 to match — and the RAM decode window is already 4 KiB. The macro placements in `librelane/classic/config.yaml` already name `u_ram_ss.gen_macro_ram.gen_sram[N].u_wrapper.u_sram_macro`, so they are aspirational until this lands.
2. **`ahb_ram` cannot drive a single-port SRAM.** Its read path uses address-phase `word_address` while its write path uses registered `word_address_r`; a flop array serves both in one cycle, a single-port macro with one `A` port cannot. `HREADYOUT` is hardwired to `'1`, so there is no stall mechanism. Needs a wait state on write-followed-by-read, or a write-data bypass.
3. **Gate-level simulation needs the macro's behavioural model** (`ip/gf180mcu_ocd_ip_sram/cells/.../sram1024x8m8wm1.v`). Synthesis consumes `__blackbox_pp.v`, so the netlist instance is empty. The model carries its own `specify` timing checks and requires `CEN` to be seen high before its first falling edge, or it latches "memory is not operational". Use Icarus, not Verilator — Verilator has no `$sdf_annotate` and ignores `specify` blocks.

### Reset controller and reset multicycle

`grouper_soc_top` drives the SoC from `reset_controller` (`hw/rtl/common/reset_controller.sv`).
It asserts reset asynchronously, then releases it while `clk_soc` is gated off, and restarts the
clock 2**`CTR_WIDTH` = 8 cycles later. The reset then passes through a named root buffer:

```
grouper_soc_top.u_glbl_rst_buf   gf180mcu_rst_buf_wrapper  (hw/pd/wrappers/)
  .u_rst_buf                     gf180mcu_rst_buf          mapped: hw/pd/tech/gf180mcu_rst_buf_mapped.v (LibreLane)
                                                           model:  hw/pd/gl/gf180mcu_rst_buf_gl_model.v (fusesoc, via hw/pd/gf180mcu_rst_buf.core)
    .u_buf                       gf180mcu_fd_sc_mcu7t5v0__buf_16
```

`librelane/classic/grouper_chip_core.sdc` hangs `set_multicycle_path -setup 8 -hold 7` on
`*u_glbl_rst_buf.u_rst_buf.u_buf/Z`. The instance names are load-bearing, and so is `CTR_WIDTH`:
if the pin isn't found, `sta.log` prints `reset root buffer … not found`. As of 2026-11-03 this
had **not yet been through synthesis or PnR**. The cell name and `I`/`Z` pins, yosys-slang
resolving a std cell instantiated in RTL, and how clock-tree synthesis copes with the
latch + AND `clk_gate` at the clock root are all unverified.

What the multicycle does and doesn't buy:

- It relaxes reset *recovery* (the setup-type check) across the ~1600 async reset pins.
- `-hold 7` keeps reset *removal* (the hold-type check) at the normal edge rather than demanding
  7 cycles. That matters because reset now launches from the ungated `clk` and is captured at the
  end of the gated `clk_soc` tree. Without the exception, that skew creates min_ff removal
  violations.
- It does nothing for data-path hold or congestion directly. The only gain there is that repair
  stops upsizing the reset tree for timing.

The macro pin order is already grouped per pad. `librelane/classic/pin_order.cfg` gives
`gpio_N_{in,out,oe,ie,cs,pu,pd,sl}` contiguously on each edge (S: 0–5, E: 6–9, N: 10–15), and
`final/def/` confirms the placed order. The config notes say moving pads between edges has broken
legalisation in the SE corner before (jobs 5329/5331).

### Plan: reduce area (in progress — continue on the NFS/SGE machine)

Goal: make the chip smaller without losing functionality, and ease the reported congestion and hold
issues on the 1675 × 1110 floorplan.

**Starting point.** Job 5357 (`librelane/classic/results/sdc_falsepath_fix_01_09_26/`, = `final/`):

- Timing: hold clean in every corner. max_ss setup has 244 violations, WNS −20.1 ns.
- 7499 max-slew violations and 644 max-cap violations.
- 32.5k logic cells and 3524 flops: 1628 `dffrnq` (with reset) and 1896 `dffq` (no reset).

Per block, from `final/nl/`; instance names keep their hierarchy prefix, so you can grep the counts:

| Block | Cells | Flops |
|---|---|---|
| picorv32 core (`u_cpu_ss.u_cpu`) | 15,683 (48%) | 1,864 |
| ↳ mul (`genblk1`) / div (`genblk2`) | 1,750 / 1,757 | 254 / 199 |
| unnamed repair/CTS buffers | 3,683 | – |
| spi_s / spi_m / dbg_ctrl | 2,813 / 2,152 / 1,772 | 366 / 330 / 304 |
| qspi / io_ss / uart | 1,615 / 1,556 / 1,166 | 207 / 169 / 172 |

The 9.7k `nand2` cells are mostly the regfile read muxes.

Steps, in order:

1. **Baseline the reset controller.** Run full PnR on the current `config.yaml` (`run-pnr` skill),
   then read it with `pnr-results`. Collect:
   - per-corner hold WNS/TNS, and whether the hold violators end on reset (`RN`) or data (`D`) pins;
   - GRT overflow;
   - reset-tree buffer count;
   - confirmation that the "not found" warning is absent.

   Check the open questions listed under the reset controller section above. Everything below is
   compared against this run.
2. **Single-port register file.** Set `.ENABLE_REGS_DUALPORT (0)` in `hw/rtl/cpu_ss.sv`.
   - Expected saving: one 32-bit 20:1 read mux, roughly 1.5–2.5k cells.
   - Same ISA, no firmware change. Instructions that read two registers take an extra cycle.
3. **Remove reset from storage-only flops.**
   - `hw/rtl/common/small_sync_fifo.sv`: move `memory` into its own reset-less
     `always_ff @(posedge clk)`. Keep reset on the pointers, `full`, `empty` and `rdata`.
   - In the same file, gate the `rdata` update with `read && !empty`, so that reading an empty FIFO
     still returns 0 after reset rather than uninitialised memory. This covers six FIFOs:
     uart, spi_s and spi_m, tx and rx each.
   - Then audit spi_s, spi_m, qspi, dbg_ctrl and uart for data registers that are always written
     before being read. Only remove reset where the register never drives a pad, a status bit, an
     IRQ or an FSM decision straight out of reset.
   - Leave `shift_reg` alone: uart tx drives the pad from it.
   - This trades `dffrnq` for the smaller `dffq` and takes pins off the reset tree.
4. **Synthesis strategy sweep.** Run `--to Yosys.Synthesis` with `SYNTH_STRATEGY` set to
   AREA 0, 1, 2 and 3. Compare `design__instance__area` and pre-placement max_ss STA, keep the
   smallest that doesn't worsen setup, and record the table in a `config.yaml` comment.
5. **Re-run PnR, then resize.** Do a full run with steps 2–4 applied and compare it with step 1.
   - If std-cell area drops materially, recompute placeable area with the arithmetic in the
     `config.yaml` comment above `PL_TARGET_DENSITY_PCT`, then shrink `DIE_AREA` in a separate run.
   - When shrinking, keep the SRAM macro placements valid and watch DPL-0036 in the SE corner.

Deliberately out of scope for now: dropping the picorv32 IRQ q-registers (`ENABLE_IRQ_QREGS`, which
needs an IRQ-vector and gp/tp firmware rework) and removing MUL/DIV (that changes the ISA).

Verification after each RTL step:

- `fusesoc run --no-export --target=lint sharc:soc_ip:grouper_soc`: 0 `%Error`.
  The command exits 1 anyway because of an edalize lint-only crash.
- After step 3, run `block-regression` for uart, spi_s and spi_m.
- Run `grouper_soc_directed` with `FW_TEST` set to each of `uart_echo`, `gpio_regs`, `spi_m`,
  `qspi`, `stdlib_*` and `debug_heartbeat`.
  `gpio_regs` already fails 13/14 on the ALTSEL reset value before any of this; that is not
  caused by this work.
- For PnR, compare against step 1: cell area, `dffrnq`/`dffq` counts, per-corner hold/setup,
  slew/cap counts and GRT overflow.

## Docs caveat

`docs/` (formerly `planning/`) is a mix of current and stale material — cross-check anything you read there against the actual RTL before relying on it.

Current structure:

```
docs/Gantt.md                                  superseded by the Progress doc
docs/Progress and Plan - 4 July 2026.md        rolling plan, dated 4 July 2026
docs/hardware/Schematic Review.md              the one confirmed-authoritative source doc
docs/hardware/design/Grouper SoC Specification.md
docs/hardware/design/blocks/{UART,GPIO Mux,SPI Master,SPI Slave,QSPI}.md
docs/hardware/verification/Grouper SoC Verification Plan.md
docs/hardware/verification/blocks/*.md
docs/software/Bootloader.md                    empty stub
```

The earlier contamination — a batch of docs describing an unrelated "Trouper" MIMO LoRa-gateway DSP ASIC — was deleted (see the Progress doc). What survives was rebuilt from the Schematic Review, but it is still **planning** material: the block docs and verification plans describe intended behaviour, and several blocks they specify are stubbed or unwired in RTL. In particular, the Verification Plan describes a ROM→RAM bank-switch boot flow that the current `ahb_interconnect_ss` address map does not implement.

Do not take register addresses, memory maps, or block descriptions from `docs/` as ground truth. Verify against `hw/rtl/`, `grouper_soc.core`, and `.github/sim-ci-targets.yaml` instead.
