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
# CTS_MACRO_BUF=<master>: swap the clock buffer that drives a macro (SRAM) clock pin to this master
# straight after CTS (rh2: the tree is built from clkbuf_2/4/8, too weak for two or three SRAMs).
# The config sets it with a directive line, "# pnr_slim: CTS_MACRO_BUF=<master>" (a comment to
# LibreLane, which rejects keys it does not know); the environment variable overrides it.
CTS_MACRO_BUF=${CTS_MACRO_BUF:-$(sed -n 's/^# pnr_slim: CTS_MACRO_BUF=\([A-Za-z0-9_]*\).*/\1/p' $CFG | head -1)}
[ -n "$CTS_MACRO_BUF" ] && echo "CTS_MACRO_BUF: $CTS_MACRO_BUF"
if [ -n "${CTS_MACRO_BUF:-}" ]; then
    python3 scripts/patch_cts_macro_buf.py $WORK/pylib/librelane/scripts/openroad/cts.tcl "$CTS_MACRO_BUF" || exit 1
fi
# DPL_DIAMOND=1: give the detailed_placement inside Odb.DiodesOnPorts the diamond-search
# legaliser, as the ECO chain does (rh1, 19 Dec 2026: the port-diode re-placement left 9
# overlaps at 86.5 %). Only that step: dpl.tcl is shared by every legalisation, and diamond
# search after the post-GRT repair moved 13k cells and grew HPWL by 41 % (rh1, step 33).
if [ -n "${DPL_DIAMOND:-}" ]; then
    python3 scripts/patch_dpl_diamond.py $WORK/pylib/librelane/scripts/openroad/common/dpl.tcl || exit 1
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
# The clock-tree patch must have run: without it the tree has a size-8 buffer on the SRAM clock pins.
if [ -n "$CTS_MACRO_BUF" ] && ls runs/$TAG/*-openroad-cts/openroad-cts.log >/dev/null 2>&1 \
   && ! grep -q "CTS: macro_buf check passed: .* all $CTS_MACRO_BUF;" runs/$TAG/*-openroad-cts/openroad-cts.log; then
    echo "CTS_MACRO_BUF FAIL: the CTS log has no passing macro_buf check for $CTS_MACRO_BUF"; exit 1
fi
# ACE slot: the west-edge PDN bridges are in the odb (pdn_cfg_ace_hz.tcl ->
# eco/ace_pdn_west.tcl), so final/gds already has them and LVS sees them.
echo "===== exit $rc ====="
exit $rc
