#!/bin/bash
# Synth (with ICG inference) -> tie ICG TE low -> resume through global route (CTS included).
set -uo pipefail
export PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
SRC=/foss/designs/grouper-sim/grouper
WORK=/foss/runs/pnr-${JOB_ID:-manual}; mkdir -p $WORK; rm -rf $WORK/grouper
cp -a "$SRC/." $WORK/grouper/ || exit 1
cd $WORK/grouper || exit 1
grep -q SYNTH_CLOCKGATE_MIN_WIDTH librelane/classic/config.yaml || { echo "stale tree"; exit 1; }
# Harden the committed sw/boot image (see pnr_slim.sh, #50); REBUILD_ROM=1 rebuilds it.
[ -n "${REBUILD_ROM:-}" ] && { ./sw/scripts/build_bootloader.sh --no-disasm || { echo ROM FAIL; exit 1; }; }
[ -s sw/boot/boot.vmem ] && [ -s sw/boot/boot.meta.vh ] || { echo "ROM FAIL: no committed sw/boot image"; exit 1; }
cd librelane/classic
# TritonCTS treats each ICG as a plain sink and never builds a tree on its Q net
# (job 9525: 59 ICGs, 1743 gated flops unbuffered, 12.6 ns skew). Patch a private
# copy of librelane's cts.tcl to hand every ICG Q net to CTS via -clk_nets.
PKG=/usr/local/lib/python3.12/dist-packages/librelane
mkdir -p $WORK/pylib && cp -a $PKG $WORK/pylib/ || exit 1
CTS_PATCH_ARGS=()
if [ "${GROUPER_CTS_NO_DUMMY_LOADS:-0}" = 1 ]; then
    CTS_PATCH_ARGS+=(--no-dummy-loads)
fi
python3 scripts/patch_cts_icg.py $WORK/pylib/librelane/scripts/openroad/cts.tcl "${CTS_PATCH_ARGS[@]}" || exit 1
# Reserve Metal2 power-stripe placement keepouts before diode insertion.
python3 scripts/patch_diode_pdn_guard.py $WORK/pylib/librelane/scripts/openroad || exit 1
export PYTHONPATH=$WORK/pylib:${PYTHONPATH:-}
LL=/foss/tools/bin/librelane; A="--pdk gf180mcuD --scl gf180mcu_fd_sc_mcu7t5v0"
$LL config.yaml $A --to Yosys.Synthesis --run-tag icg --overwrite || { echo "synth failed"; exit 1; }
SD=runs/icg/06-yosys-synthesis
python3 scripts/tie_icg_te.py $SD/grouper_soc_chip_core.nl.v || exit 1
grep -c "\.TE(" $SD/grouper_soc_chip_core.nl.v
$LL config.yaml $A --with-initial-state $SD/state_out.json --from ${FROM_STEP:-Checker.NetlistAssignStatements} \
    ${TO_STEP:+--to $TO_STEP} --run-tag icg_full --overwrite
echo "===== exit $? ====="
