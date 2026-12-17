# `ace_hz_qspi2_17_12_2026`: QSPI tapeout build, PnR and ECO (in progress)

PnR of `work/qspi-tapeout` at `7663b79` (QSPI RTL as of `fa761fd`: review round 3,
window data-integrity formal, no stream across the top of the PSRAM) in the ACE
slot at 10 MHz. Run locally (macOS) on 17 Dec 2026 with LibreLane 3.1.0rc1 (the
16 Dec `ace_hz_qspi` run used 3.1.0.dev8) and the OpenROAD from `~/Documents/EDAs`.
Run directories and `build/pnr_qspi2/` are not committed; `scripts/` holds the
kit, `scripts/RUNBOOK.md` the stage order.

## Base run (`ace_hz_qspi2`)

Synthesis: 25,857 cells, 600,343 um^2 (+0.9 % on `ace_hz_qspi_syn`), 0 latches,
0 check problems. Routed: max_ss setup -5.68 ns, hold clean, 14 route DRC (stopped
at the IR-drop connectivity check on VSS, as 16 Dec did on VDD with 8). SIO read
setup slack +36.6 ns (ss) / +60.6 ns (ff).

## ECO chain

1. Rip-up of the 15 DRC nets: 1 route DRC left.
2. Timing ECO: legalisation failed (`DPL-0036`) with the default
   `-incremental -use_diamond_legalizer`; passed with `-use_diamond_legalizer`,
   `ECO_SLEW_MARGIN=0 ECO_CAP_MARGIN=0` (the 16 Dec `v3_nomargin_full` settings).
3. Antenna ECO 2, slew ECO (38 resized, 10 buffered), antenna ECO 3: antenna 0.
4. Two Metal2 same-net notches (0.18 um < 0.28 um) where the router jogs into
   the `gpio_10_PDRV0` and `gpio_17_PDRV0` pins from below; a reroute repeats
   them. `scripts/patch_notch.tcl` adds a Metal2 rect spanning the pin's width
   from the jog to the pin. OpenROAD has no DRC-only check, so the pre-patch
   route-DRC report (2) was passed to sign-off on purpose; Magic and KLayout judge it.

## Sign-off 1 (`ace_hz_qspi2_signoff`)

| | 16 Dec `ace_hz_qspi_signoff2` | `ace_hz_qspi2_signoff` |
|---|---|---|
| setup WS ss / tt / ff | +6.41 / +26.4 / +27.8 ns | +7.97 / +26.76 / +28.03 ns |
| hold WS ss / tt / ff | +1.77 / +0.69 / +0.25 ns | +1.88 / +0.80 / +0.34 ns |
| Magic / KLayout DRC, LVS, antenna | 0 | 0 |
| KLayout full deck, bridged GDS | 0 | 0 |
| route DRC (flow) | 0 | 2 (pre-patch report, see above) |
| disconnected pins | 2 | 2 |
| max slew / max cap (max_ss) | 73 / 214 | 97 / 230 |

LibreLane exits 2 only on the carried route-DRC count.

## In progress: slew/cap

- Data nets: `scripts/drvfix.tcl` from sign-off max_ss parasitics: 33 slew nets,
  230 cap pins; 25 resizes and 153 buffers (`ECO_BUF_PREFIX=drv2_buf_`, since
  `slew_buf_*` exists), applied by `apply2.tcl`.
- Clock nets: 83 clock buffers and 2 `icgtp_1` over the 0.2 pF design limit
  (median 0.29, worst 0.83 pF), all within their library limits, so waived by
  the SDC policy of 14 Dec. `scripts/clkclone.tcl` tries to fix them anyway by
  cloning each driver (same input) and splitting its loads by location (~132
  clones at 0.16 pF), and upsizing the two clock gates. Accept only if extracted
  hold/setup stay clean; otherwise the alternative is a CTS rerun with `CTS_MAX_CAP`.

Then antenna ECO, sign-off 2, PDN bridges, KLayout full deck and density.

## Timing review: HWDATA -> HREADYOUT (17 Dec 2026)

Tim flagged write-data paths into `HREADYOUT` in the SPI master and QSPI.
On `ace_hz_qspi2_signoff`:

- SPI master: present. The illegal CPOL/CPHA check (`HWDATA[0] != HWDATA[1]`,
  GRPR-SPIM-016) drove `err_req` and so `HREADYOUT`/`HRESP` combinationally.
  Its `HREADYOUT` cone was 139 gates reaching 12 Hazard3 core flops through
  `spi_m_HWDATA[1]`. Worst max_ss path: core flop (15.5 ns) -> HWDATA (31.2) ->
  `spi_m_HREADYOUT` (35.6) -> HREADY buffer (38.7) -> Hazard3 CSR flop (99.1),
  slack +9.22 ns against a worst of +7.97 ns.
- QSPI: absent. `HREADYOUT` comes from 8 QSPI flops only (16 gates); worst path
  through it +23.1 ns.

Fixed in RTL after this sign-off: a `CTRL` write covering lane 0 now takes one
wait state, the compare is registered, and the response comes from the register
(`ahb_spi_m.sv`, `cfg_stall`/`cfg_wait_r`/`cfg_bad_r`). Yosys on the block:
`HWDATA` in the `HREADYOUT` cone before, not after. `ahb_spi_m_directed` 28/28
including the new `test_ctrl_mode_check_is_registered` (fails on the old RTL),
`sw_spi_m` 9/9, `periph_ss` formal soc/soc_waived/bmc/cover/qmem pass. The RTL
change means this sign-off is superseded: synthesis and PnR have to be rerun.
