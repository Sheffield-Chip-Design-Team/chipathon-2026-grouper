# Where `final/` comes from

`final/` holds kingmohd's `ace_hz_int_signoff` views (Hazard3, ACE slot 1620×1620 µm),
exported on 2026-12-15 from the tarball he shared:

| | sha256 |
|---|---|
| `ace_hz_int_signoff_views.tar.gz` | `1df850daac267f1068bb9a639c104db0df3df463f29c41a674c4f6dee4b7ecd7` |
| `final/gds/grouper_soc_chip_core.gds` (**bridged**, from the tarball's `bridges/`) | `00d9634e7644b285ccf221106bff179f3e5b5525ac9c06536090f0205ab40b72` |
| the flow's unbridged streamout (not shipped; `final/klayout_gds`, `final/mag_gds` are the flow's own) | `7ea030dc2d8a12baf44798aecc685221b5d5dc5aafa9ac35e1e86d17128850fa` |

The GDS to submit is `final/gds/grouper_soc_chip_core.gds`: the flow streamout plus the
west-edge PDN bridges (`librelane/classic/scripts/build_ace_pdn_bridges.py`). Every other
view is the tarball's, unchanged. The macOS `._*` files and the 30 `../../../reports/...`
entries in the tarball were left out.

## Checks on the cluster tool image

| Job | What | Result |
|---|---|---|
| 10433 | KLayout `gf180mcu.drc`, `decks=all`, on the bridged GDS | 3: M4.4, M5.4, MT.3 (die metal-coverage rules; fill is added at chip level). No geometric violations. `drc_bridged.lyrdb` is kingmohd's report of the same deck |
| 10433 | Magic extraction of the bridged GDS (SRAM abstract) vs `final/pnl`, Netgen | Circuits match uniquely: 29,884 devices, 29,851 nets |
| 10433 | OpenSTA on `final/nl` + `final/spef` + `final/sdc` | setup/hold WS: max_ss +0.885 / +1.202, nom_tt +23.689 / +0.469, min_ff +26.255 / +0.154 ns; TNS 0 |
| 10434 | LibreLane re-sign-off from `OpenROAD.CheckAntennas-1` (`eco/signoff_eco.sh`) | matches the tarball's `metrics.json`: setup max_ss +0.885 ns, hold met, Magic/KLayout DRC 0, LVS 0, antenna 0. Max slew 25 / max cap 160 at max_ss (waiver item B3). `resign_10434_metrics.json` |
| 10430 | Zero-delay GLS boot tests on `final/nl` | flops at 0: 4/4 pass; flops at 1: 4/4 pass; random power-up not run (cancelled to export) |

`route__drc_errors` in 10434 was fed an empty report, so it repeats kingmohd's ECO result
(0) rather than measuring it. Full summary of 10433: `recheck_10433_summary.txt`.

Still open before submission: the organisers' 30-pad DEF replacing the placeholder pins,
the slew/cap waiver (B3) and `drc_ready` in `info.yaml` (B4). See
`../tapeout_readiness_15_12_2026.md`.
