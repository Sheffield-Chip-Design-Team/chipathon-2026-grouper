# Gate-level simulation, JTAG at gate level, leftover physical checks and bring-up (2026-12-16)

Design: `main` @ `aa06178`, hzfix signoff (`final/nl`, `final/sdf`, `final/gds`, `final/odb`).
Follows `reports/signoff_sta_cdc_16_12_2026/REPORT.md` (timing margin, constraints, CDC).

| Area | Result |
|---|---|
| GLS: boot, bank switch, RAM (zero-delay and SDF) | **pass**, every run |
| GLS: JTAG debug path (zero-delay and SDF) | **pass**, every run |
| GLS: firmware tests (17) | 14 pass; the other 3 are test issues that fail the same way on RTL (section 1.3) |
| Metal density | Our block cannot reach 30% on Metal4/5 with the PDK's default fill; it needs the relaxed fill mode at chip level |
| Electromigration | Internal grid clean; **the west-edge supply entry exceeds the Metal4 DC limit 1.3–1.6×** |
| Bring-up | Guide, first program and OpenOCD config, all tested in simulation against the RTL |

## 1. Gate-level simulation

Icarus + cocotb on `final/nl` with the SRAM macro models (`hw/tb/top/run_chip_core_gl.py`), run locally in
parallel. Each run starts from the netlist ROM: the bootloader prints `hi` at 19200 baud (`f_clk / 520`).

### 1.1 Boot, bank switch and RAM (`test_chip_core_gl`, 4 tests)

| Run | Flops start at | Result | Wall time |
|---|---|---|---|
| zero-delay | 0 | 4/4 | 143 min |
| zero-delay | 1 | 4/4 | 142 min |
| SDF min_ff_n40C_3v60 | random | 4/4 | 255 min |
| SDF max_ss_125C_3v00 | random | 4/4 | 256 min |

### 1.2 JTAG debug path (`test_hazard3_gl`, new, 3 tests)

The existing JTAG test (`test_hazard3`) loads an image over the UART first, which takes about 1.3 s of simulated
time at 19200 baud: days of wall clock on this netlist. `test_hazard3_gl` does the same debug operations on the
running ROM bootloader instead, so it needs no image:

- **`gl_debug_halt_sba`**: IDCODE 0x00000067; halt (lands in the ROM, `dpc` 0x82, `sp` 0x40001ff0). Then
  system-bus writes and reads at both RAM banks and at `GPIO_OUT` (checked on the pads), each restored, since
  RAM + 0x1FF0 is the bootloader's own stack frame. Then resume, let it run, halt again and check it is still in
  the ROM with the same `sp`.
- **`gl_debug_resets`**: hart reset with halt-on-reset (`dpc` = 0, `GPIO_OUT` kept), then resume prints `hi`
  again. ndmreset restarts the ROM and keeps `GPIO_OUT`.
- **`gl_dmihardreset`**: TCK = f_clk to force a busy DMI, then clear it with `dtmcs.dmihardreset`; the hart keeps
  running and is not reset.

| Run | Flops start at | Result | Wall time |
|---|---|---|---|
| zero-delay | 0, then random | 3/3, 3/3 | 43 min |
| SDF min_ff_n40C_3v60 | random | 3/3 | 44 min |
| SDF max_ss_125C_3v00 | random | 3/3 | 44 min |

`run_chip_core_gl.py --jtag` builds a wrapper (`gl_jtag_top`) that brings JTAG, UART and GPIO out to the test.

**A false pass in the existing RTL test.** Hazard3's debug module reaches GPRs only through abstract commands. An
abstract read of a CSR such as `dpc` (0x7b1) fails with `cmderr` 2 (not supported) and leaves `data0` unchanged.
OpenOCD also says so ("Disabling abstract command reads from CSRs"). `test_hazard3.hazard3_debug_resets` read
`dpc` that way and compared it with 0, so its "halted at 0x0" check could not fail. `Jtag` in `test_hazard3.py`
now has:

- `abstract()`, which fails on any `cmderr` and clears it;
- `read_gpr()`;
- `read_csr()`, which goes through the program buffer (`csrr s0, csr; ebreak`) and restores `s0`.

Both JTAG modules use these, and both pass 3/3 on RTL with real reads.

### 1.3 Firmware tests (`test_chip_core_gl_fw`, 17 images)

**Image load moved from UART to JTAG.** At 19200 baud the UART load is about 1.3 s of simulated time per image.
That came to roughly four days of wall clock per job, and it is why the `gls *` jobs in CI hit GitHub's 6-hour limit.
The test now writes the image through the debug module's system-bus access, at TCK = 10 MHz with address
auto-increment, and reads every word back. That takes about 11 ms of simulated time. Only the `B` (bank switch)
still goes over the UART, so the reboot and the UART retiming are the same as on the bench.

- `GL_FW_LOAD=uart` restores the old path.
- `GL_FW_JTAG_HALF_NS` and `GL_FW_JTAG_IDLE` set TCK and the Run-Test/Idle count.
- The test pulses TCK during reset. The TAP's reset is asynchronous, but in simulation the TCK-domain flops only
  take it on a TCK edge. Without the pulses every DMI access returned busy (op 3).

Results (flops start at 0, 6 in parallel, 19–95 min each):

| Test | Netlist | Note |
|---|---|---|
| hello_world, uart_echo, uart_irq, gpio_regs, rom_oob, fibonnaci, stdlib_fmt_conv, stdlib_fmt_width, stdlib_mem, stdlib_str, stdlib_strtoul | pass | |
| qspi | 8/8, pads checked | rerun after the race fix (10 min): pads show the 0x35 single-bit command and the quad `a5 123456 c3`. The first run hit the same race, so its pad checker missed the first command and waited 13 h with no timeout after the firmware's own PASS. The QSPI captures now time out |
| spi_m | 9/9 | after the race fix below; 6/9 before it |
| reset_inflight | 5/5 | same race; 4/5 before the fix |
| gpio_echo | 5/6 | the synchronised read-back straight after a write; PR #55 fixes the test. Same on RTL |
| debug_heartbeat | no `TEST_BEGIN` | not a CI test; fails the same way on RTL. It is the picorv32 SPI debug unit's image and never prints; drop it from the Hazard3 list |
| busfault_repro | hangs after `b = cdefgfg` | scratch repro, left out of CI on purpose; fails the same way on RTL. Deleted |

**The spi_m race.** `test_chip_core_gl_fw` waited for the `TEST_BEGIN` line before starting the test driver. For
spi_m and reset_inflight, that driver is what starts the APS6404L model; for qspi, it is the pad checker. The firmware sends Reset Enable (0x66) and
Reset (0x99) straight after printing the line, before the UART monitor has the whole line. So the model joined
mid-command: it decoded opcode 0x50 and missed the write and the read, and the reads came back 0 and 0xff. The
driver now starts before the `TEST_BEGIN` wait, as `test_soc`'s own tests do. On RTL, spi_m now passes 9/9 (the
model sees `0x66 0x99 0x02 0x03 0x0b`) and reset_inflight 5/5. `main`'s copy of the test has the same race.

All five failures in the first run were reproduced on RTL under the same boot and JTAG load (`boot_gl` target).
None is a netlist difference.

## 2. Leftover physical checks

**How these were run.** All four checks ran locally on the signed-off views in `final/`: the bridged GDS, the routed
odb, the SPEF and the SDC. The scripts are in `hw/pd/checks/`, and none of them changes the layout. DRC, LVS and
antenna are not repeated here; they come from the hzfix sign-off (`reports/ace_hz_hzfix_15_12_2026/NOTES.md`).

| Check | Script | Tool | What it does |
|---|---|---|---|
| Metal density (2.1) | `metal_coverage.py` | KLayout batch | Merges each metal layer of the GDS and divides its area by the block's bounding box. Run on the GDS as built, after the PDK's `fill_all.rb` with default settings, and after it in the relaxed `MetalN_ignore_active` mode |
| Power (2.2) | `power.tcl` | OpenROAD `report_power` | Loads the routed odb, the per-corner cell and SRAM libraries, the sign-off SDC and the extracted SPEF. Reports power with the default activity, then with every net toggling at 0.5 per cycle |
| EM, internal grid (2.3) | `pdnsim_em.tcl` | OpenROAD PDNSim | `analyze_power_grid -enable_em` with the 0.5-activity currents and sources on the straps (`-source_type STRAPS`) |
| EM, supply entry (2.3) | `em_entry.py` | Python | 1-D model of the west Metal4 ring, fed by the six Metal2 fingers per net from `A12_ACE.def`, with the nearest Metal5 crossings as ideal sinks. Compared with the techlef DC limit |
| EM, candidate fix (2.3) | `em_entry_fix.py` | Python/numpy | 2-D version: Metal4 ring and a Metal5 stripe joined by via4 along their length. A study only; nothing in the GDS |

```bash
klayout -b -r hw/pd/checks/metal_coverage.py -rd gds=final/gds/grouper_soc_chip_core.gds
REPO=$PWD PDK_ROOT=$PWD/gf180mcu CORNER=tt_025C_3v30 RC=nom openroad -exit hw/pd/checks/power.tcl
REPO=$PWD PDK_ROOT=$PWD/gf180mcu CORNER=ff_n40C_3v60 RC=min V=3.6 openroad -exit hw/pd/checks/pdnsim_em.tcl
python3 hw/pd/checks/em_entry.py
python3 hw/pd/checks/em_entry_fix.py [--before]
```

The scripts' headers list the environment variables each one reads.

### 2.1 Metal density (M4.4, M5.4, MT.3: > 30% over the die)

`klayout -b -r hw/pd/checks/metal_coverage.py -rd gds=<gds>` measures coverage over the block's bounding box. Fill
is the PDK's `libs.tech/klayout/tech/drc/filler_generation/fill_all.rb`.

| | Metal1 | Metal2 | Metal3 | Metal4 | Metal5 |
|---|---|---|---|---|---|
| `final/gds`, no fill | 39.6% | 36.1% | 41.1% | 10.5% | 9.8% |
| PDK fill, default | 40.1% | 36.4% | 41.4% | 11.0% | 19.4% |
| PDK fill, `-rd Metal4_ignore_active=true -rd Metal5_ignore_active=true` | 40.1% | 36.4% | 41.4% | **29.7%** | **26.2%** |

By default the fill keeps 2 µm clear of any shape on the same metal (DM.3) and on the metals directly above and
below (DM.4–DM.7). With Metal3 at 41% under Metal4 and Metal5, that leaves almost no room. The relaxed
`MetalN_ignore_active` mode drops the above/below clearance and draws the fill as ordinary metal (the script's
own comment: "Insert dummy metal fill as active metal"). The 2 µm same-layer clearance stays.

The cost is coupling. Fill then sits directly over and under signal routing on the adjacent layers. Neither the
extra capacitance nor the relaxed fill's DRC has been checked here. Even then our block alone stays under 30% on
Metal4/5, so the die-level figure depends on the padframe and the empty die area.

The organisers' integration repo (`chipathon2026` @ `7ef5dcf`, `agent/project-padframe-makefile` @ `5f41f66`)
has **no metal-fill step**, only pad fillers. Someone needs to confirm with the organisers or wafer.space that
chip-level fill runs, and in the relaxed mode.

### 2.2 Power

OpenROAD `report_power` on `final/odb` with SPEF (`hw/pd/checks/power.tcl`):

| Corner | Default activity | Every net 0.5/cycle |
|---|---|---|
| nom_tt_025C_3v30 | 24.7 mW | 54.6 mW |
| min_ff_n40C_3v60 | 29.0 mW | 64.3 mW |
| max_ss_125C_3v00 | 21.3 mW | 47.0 mW |

### 2.3 Electromigration

PDK limits (techlef, DC): Metal1–4 0.67 mA/µm, Metal5 1.5 mA/µm, 0.18 mA per via cut.

**Internal grid: clean.** `hw/pd/checks/pdnsim_em.tcl` ran PDNSim with sources on the straps and every net at 0.5
activity (pessimistic):

- worst IR drop 2.1 mV;
- worst branch 1.46 mA, through a via stack;
- worst strap 0.87 mA, on a 5.04 µm Metal2 strap with a 3.4 mA limit;
- Metal1 0.13 mA.

**Supply entry: over the limit.** PDNSim's graph does not model the west ring segment between the straps, so
`hw/pd/checks/em_entry.py` uses a 1-D model. It takes the six Metal2 fingers per net from the ACE DEF. Those
fingers are bridged onto the 5 µm Metal4 core ring with 752 via2 and 752 via3 cuts per net. All current leaves
the finger zone through the ring's two Metal4 branches, each with a 3.35 mA DC limit:

| Chip current | Busier branch, VDD | Busier branch, VSS |
|---|---|---|
| 7.5 mA (tt, default activity) | 5.03 mA (1.50×) | 4.42 mA (1.32×) |
| 8.0 mA (ff 3.6 V, default activity) | 5.36 mA (1.60×) | 4.72 mA (1.41×) |
| 17.9 mA (ff 3.6 V, 0.5 activity) | 11.99 mA (3.58×) | 10.55 mA (3.15×) |

Even an even split of 7.5 mA (3.75 mA per branch) is over the limit. The via stacks (752 cuts) and the
ring-to-strap junctions (72 via4 cuts each) are well inside theirs.

- **Risk.** This is a formal violation of the DC EM rule. The techlef gives the limit without its basis, but
  foundry EM limits are normally set for a long lifetime at an elevated junction temperature, and EM lifetime
  falls steeply with temperature and current density. So a 1.3–1.6× overload at room temperature is a small
  practical risk for bench bring-up; it is not a lifetime guarantee.
- **Fix, if wanted.** Widen the west Metal4 ring, or add a Metal5 strap through the finger zone. Both are layout
  changes, and both mean a PnR/ECO rerun.

### 2.4 What these checks do not cover

- **The EM models are hand-built.** The supply-entry model is a 1-D resistor chain with ideal sinks and the techlef's
  sheet resistance and current limits; the fix study is 2-D. That is enough to show a clear overload, and even an even
  split of 7.5 mA (3.75 mA per branch) is over the limit, so the verdict does not hinge on the model's details. It is
  not a sign-off EM tool, and PDNSim, as run here, does not see the ring segment where the supply enters.
- **The relaxed fill is unchecked.** Neither its own DRC nor the coupling capacitance it adds to the signal routing
  above and below has been analysed.
- **Power uses library switching activity**, not activity from simulating real firmware. The 0.5-per-cycle case is a
  pessimistic bound, not a measurement.

## 3. Bring-up preparation

- **`docs/guide/bring-up.md`**, in the Quarto nav after `guide/flow.md`. It covers:
  - equipment and pads;
  - the clock/baud table (`baud = f_clk / 520`; 19231 at 10 MHz), clock fallbacks, and TCK ≤ f_clk / 10;
  - setup vs hold behaviour when the clock changes;
  - an ordered procedure: supply current in reset, then clock/reset, the `hi` banner, a ROM read and RAM test
    from the bootloader, JTAG with OpenOCD, `first_light`, then firmware tests in order (hello_world →
    uart_echo/uart_irq → gpio_regs/gpio_echo → stdlib/fibonnaci → spi_m → qspi);
  - a fault-finding table and scope test points;
  - how to rehearse the procedure in simulation.
- **`sw/bringup/first_light.S`** (120 bytes, `sw/bringup/build.sh`):
  - prints `UP`;
  - drives every GPIO at `gpio_n = f_clk / 2^(n+6)`, so a frequency counter on `gpio_0` reads the core clock;
  - echoes UART bytes.
- **`sw/bringup/openocd/grouper.cfg`**: IR length 5, expected IDCODE 0x00000067, system-bus memory access first,
  work area at 0x1c00. **`sim.cfg`** points OpenOCD at the simulation over `remote_bitbang`; the bridge is
  `hw/tb/tb_utils/remote_bitbang.py`.
- **`bringup` target** of `grouper_soc_directed` (RTL, Verilator, `hw/tb/top/test_bringup.py`):
  - `first_light`: pass. Banner; gpio_0 over 16 periods = 1026 clocks (1024 expected); gpio_3 over 4 periods =
    2043 (2048); echo.
  - `openocd`: pass, with OpenOCD 0.12.0. IDCODE found; datacount 1, progbufsize 2, XLEN 32,
    `misa` 0x40801014; `reg a3`, `mdw` and `mww`/`mdw` round-trip.
  - `gdb`: pass, with GDB 15.1 (`riscv-none-elf-gdb`) through OpenOCD's GDB server, on `first_light`:
    - `load` and `compare-sections` ("matched");
    - a software breakpoint at `loop` (0x40), then `continue`;
    - `s0`/`s1` read (0x80003004 / 0x80004000), `stepi` to 0x44, and `x/wx` on `GPIO_OE` (0x000fffff);
    - `monitor resume` and `detach`; then a check over JTAG that the hart runs with no breakpoint left in RAM,
      and that it still echoes the UART.
  - The OpenOCD tests are skipped if `openocd` is not on PATH, and `gdb` also needs `riscv-none-elf-gdb`
    (or `GDB=`). The target takes about 11 minutes, mostly the GDB session.

### 3.1 Findings from reviewing the OpenOCD work

1. **OpenOCD leaves the hart halted when GDB detaches.** After `stepi` then `detach`, `dcsr` shows cause 4
   (step) at `dpc` 0x44. On the bench, quitting GDB would look like a dead chip.
   - `grouper.cfg` now adds the standard `gdb-detach { resume }` handler. It is **not exercised** in
     simulation: OpenOCD did not notice GDB's disconnect within 2 minutes of wall clock there.
   - The guide and the test use `monitor resume` before `detach`.
2. **The work area was unsafe** (0x1c00, 1 KiB). Before the bank switch that is ROM, so writes there fail
   silently. After it, it overlaps the top of RAM, where the firmware stack starts (`_estack` = 0x2000). Nothing
   needs a work area, so it is removed.
3. **OpenOCD's DMI timeout is 2 s of wall clock**, too short for a simulation on a busy machine: "DMI operation
   didn't complete", then examination failed. The tests set `riscv set_command_timeout_sec 120`; `sim.cfg`
   explains why.
4. **The bitbang bridge could hang the simulation.** If OpenOCD exited without a clean `Q`, `run()` spun forever.
   `RemoteBitbang.run(until=...)` now stops when the OpenOCD process has exited.
5. **A port probe raced GDB.** OpenOCD takes one GDB connection at a time, and a readiness probe still in that
   slot got the real GDB rejected. The test now waits for OpenOCD's "Listening on port" log line instead.
6. **A weak IDCODE assertion.** It passed on any "0x67" substring; it now checks the exact "tap/device found"
   line.
7. **Gaps in the guide**, now covered:
   - TCK must never exceed 10 MHz: sign-off timed `jtag_tck` as a 100 ns clock.
   - With no SRST, OpenOCD's `reset` is ndmreset, which keeps the bank switch, so after a load it restarts the RAM
     image; pulse `rst_n` to get back to the bootloader.
   - How to attach GDB.

## 4. Open items

1. Confirm chip-level metal fill with the organisers (section 2.1). Issue #58 (`issues/metal_fill.md`).
2. Decide on the supply-entry EM finding (section 2.3): waive it for bench use, or change the layout. Issue
   #57 (`issues/em_supply_entry.md`). A Metal5 stripe alone fixes VDD but leaves VSS at 1.06×
   (`hw/pd/checks/em_entry_fix.py`).
3. Merge PR #55 (gpio_echo).
4. Bring the JTAG load and the spi_m race fix to `main`, so the CI `gls *` jobs fit in 6 hours.
5. ~~`debug_heartbeat` and `busfault_repro`.~~ Done: `test_busfault_repro.c` (a picorv32-era scratch repro) is
   deleted. `test_debug_heartbeat.c` stays with the picorv32 debug-unit suite it serves (`test_debug.py`, the
   disabled `debug_unit` target); it is not a Hazard3 test, and the JTAG tests above cover its purpose.
6. `sw/boot/boot.*`: the `build_bootloader*` FuseSoC hooks still rewrite the committed mask-ROM image, because
   simulation reads `boot.meta.vh` from there. Restore it with `git checkout -- sw/boot` after a run. Now guarded:
   `sw/boot/mask_rom.sha256` records the layout ROM (`boot.vmem` md5 `5c4d4f24…`), `sw/scripts/check_mask_rom.sh`
   checks it and runs in CI (`sim-ci.yml`, `load-config`), and `build_bootloader.sh` warns whenever it leaves
   `sw/boot` different. Checked on a clean checkout of `0c055d6` (passes; a one-byte change fails it). The step
   has not run on a GitHub runner yet: `sim-ci.yml` runs on pushes to `main` and on PRs.
7. The guide's binary R/W snippet (`docs/guide/bring-up.md` step 4) is now a test, `guide_rw` in the `bringup`
   target. It runs the snippet unedited against the RTL bootloader through a stand-in `serial` module: the ROM
   words match the guide, all 2,044 RAM words read back, and the bootloader still answers afterwards. With the
   snippet changed to write all 8 KiB, it fails at the read-back, so it does catch the stack overwrite the guide
   warns about.
