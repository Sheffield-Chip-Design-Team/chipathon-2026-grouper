# Layout chain for `ace_hz_em_signoff7`

These are copies of the scripts in `build/pnr_em/` (git-ignored) that produced `ace_hz_em_signoff7`, kept so the
layout can be rebuilt from a clone. They hold absolute paths from the machine they ran on
(`/Users/el1mre/Documents/Grouper/...`); set `G`, `PDK_ROOT` and the tool paths in `env_hdr.sh` before reuse.
The ECO Tcl they call is in `librelane/classic/eco/`.

Order, as run (19 Dec 2026):

| step | script | output |
|---|---|---|
| base run `ace_hz_em` | `00_base.sh`, `01_base_prep.sh` | `librelane/classic/runs/ace_hz_em{_syn,}`, `base/` |
| ECO chain | `chain_local.sh` (rip, timing ECO, antenna ECO, slew ECO) | `out/` |
| DRV pass | `drvfix.tcl`, `apply2.tcl` / `apply3.tcl`, `drv_pass*.sh`, `clkclone.tcl` | DRV-fixed odb |
| west PDN entry, rounds 1-5 | `librelane/classic/eco/ace_pdn_west.tcl`, `chain_tail2..6.sh`, `drop_stack.tcl` | `out/tail*` |
| Via4 fix, net1800 reroute, pin trim | `via4_overlap_fix.tcl`, `via_rule_fix.tcl`, `rip_net.tcl`, `guide_route.tcl`, `pin_trim.tcl`, `fix_tail.sh`, `ant5.sh`, `ant6.sh` | `out/via4fix5` (= signoff4 input) |
| SRAM edge straps and sign-off | `sram7.sh` (`librelane/classic/eco/sram_edge_straps.tcl`, `signoff_eco_local.sh`) | `ace_hz_em_signoff7`, `out/bridges7`, `out/drc7` |

`RUNBOOK.md` is the runbook written for the qspi2 run that this chain was adapted from.
