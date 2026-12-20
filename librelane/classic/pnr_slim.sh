#!/bin/bash
# Synth (with ICG inference) -> tie ICG TE low -> resume through global route (CTS included).
set -uo pipefail
CFG=${1:-config_slim.yaml}; TAG=${2:-slim}   # e.g. pnr_slim.sh config_ace_hz.yaml ace_hz
export PDK_ROOT=${PDK_ROOT:-/foss/pdks} PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
SRC=${SRC:-$(cd "$(dirname "$0")/../.." && pwd)}
# /foss/designs is read-only inside the scheduler's container, so build from a copy there.
# Anywhere else, build in place.
if [[ $SRC == /foss/designs/* ]]; then
    WORK=/foss/runs/pnr-slim-${JOB_ID:-manual}; mkdir -p $WORK; rm -rf $WORK/grouper
    cp -a "$SRC/." $WORK/grouper/ || exit 1
    REPO=$WORK/grouper
else
    REPO=$SRC; WORK=$SRC/build/pnr-$TAG; rm -rf $WORK/pylib
fi
cd $REPO || exit 1
grep -q SYNTH_CLOCKGATE_MIN_WIDTH librelane/classic/$CFG || { echo "stale tree"; exit 1; }
grep -q GROUPER_LITE hw/pd/grouper_soc_chip_core.sv || { echo "guard: GROUPER_LITE gating missing"; exit 1; }
# uart_rx and the GPIO inputs are async (false path); since the QSPI build the
# SIO pads gpio_11..14 are timed against the generated SCK instead, so the SDC
# builds the async list in a loop rather than one get_ports line.
grep -q "set async_in_ports \[get_ports uart_rx\]" librelane/classic/grouper_chip_core.sdc &&
  grep -q "set_false_path -from \$async_in_ports" librelane/classic/grouper_chip_core.sdc ||
  { echo "guard: uart_rx/GPIO false path missing"; exit 1; }
# Harden the committed boot ROM image. Rebuilding it here used the machine's own
# compiler (cluster GCC 16.1.0 vs the pinned xPack 14.2.0), so the mask ROM drifted
# from sw/boot/ (#50, twice). REBUILD_ROM=1 rebuilds it; commit the result.
if [ -n "${REBUILD_ROM:-}" ]; then
    ./sw/scripts/build_bootloader.sh --no-disasm || { echo ROM FAIL; exit 1; }
fi
[ -s sw/boot/boot.vmem ] && [ -s sw/boot/boot.meta.vh ] || { echo "ROM FAIL: no committed sw/boot image"; exit 1; }
echo "boot ROM: sw/boot/boot.vmem md5 $(md5sum sw/boot/boot.vmem | cut -d' ' -f1)"
cd librelane/classic
# TritonCTS treats each ICG as a plain sink and never builds a tree on its Q net
# (job 9525: 59 ICGs, 1743 gated flops unbuffered, 12.6 ns skew). Patch a private
# copy of librelane's cts.tcl to hand every ICG Q net to CTS via -clk_nets.
PKG=$(python3 -c 'import librelane, os; print(os.path.dirname(librelane.__file__))') || exit 1
mkdir -p $WORK/pylib && cp -a $PKG $WORK/pylib/ || exit 1
python3 scripts/patch_cts_icg.py $WORK/pylib/librelane/scripts/openroad/cts.tcl || exit 1
# DPL_DIAMOND=1: give LibreLane's detailed_placement the diamond-search fallback, as the
# ECO chain does (rh1, 19 Dec 2026: the port-diode re-placement left 9 overlaps at 86.5 %).
if [ -n "${DPL_DIAMOND:-}" ]; then
    D=$WORK/pylib/librelane/scripts/openroad/common/dpl.tcl
    sed -i.bak 's/-max_displacement \[subst { \$::env(PL_MAX_DISPLACEMENT_X) \$::env(PL_MAX_DISPLACEMENT_Y) }\]$/& -use_diamond_legalizer/' $D
    grep -q use_diamond_legalizer $D || { echo "DPL_DIAMOND patch failed"; exit 1; }
fi
export PYTHONPATH=$WORK/pylib:${PYTHONPATH:-}
LL=${LL:-librelane}; A="--pdk $PDK --pdk-root $PDK_ROOT --manual-pdk --scl $STD_CELL_LIBRARY"
$LL $CFG $A --to Yosys.Synthesis --run-tag ${TAG}_syn --overwrite || { echo "synth failed"; exit 1; }
SD=runs/${TAG}_syn/06-yosys-synthesis
python3 scripts/tie_icg_te.py $SD/grouper_soc_chip_core.nl.v || exit 1
grep -c "\.TE(" $SD/grouper_soc_chip_core.nl.v
[ -n "${SYNTH_ONLY:-}" ] && { echo "===== synth only done ====="; exit 0; }
$LL $CFG $A --with-initial-state $SD/state_out.json --from ${FROM_STEP:-Checker.NetlistAssignStatements} \
    ${TO_STEP:+--to $TO_STEP} --run-tag $TAG --overwrite
rc=$?
# ACE slot: the west-edge PDN bridges are in the odb (pdn_cfg_ace_hz.tcl ->
# eco/ace_pdn_west.tcl), so final/gds already has them and LVS sees them.
echo "===== exit $rc ====="
exit $rc
