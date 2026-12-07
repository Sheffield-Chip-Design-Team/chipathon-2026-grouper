#!/bin/bash
# Synth (with ICG inference) -> tie ICG TE low -> resume through global route (CTS included).
set -uo pipefail
export PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
SRC=/foss/designs/grouper-sim/grouper
WORK=/foss/runs/pnr-slim-${JOB_ID:-manual}; mkdir -p $WORK; rm -rf $WORK/grouper
cp -a "$SRC/." $WORK/grouper/ || exit 1
cd $WORK/grouper || exit 1
grep -q SYNTH_CLOCKGATE_MIN_WIDTH librelane/classic/config_slim.yaml || { echo "stale tree"; exit 1; }
grep -q GROUPER_LITE hw/pd/grouper_soc_chip_core.sv || { echo "guard: GROUPER_LITE gating missing"; exit 1; }
grep -q "set_false_path -from \[get_ports {uart_rx gpio_\*_IN}\]" librelane/classic/grouper_chip_core.sdc || { echo "guard: uart_rx false path missing"; exit 1; }
./sw/scripts/build_bootloader.sh --no-disasm; [ -s sw/boot/boot.vmem ] || { echo ROM FAIL; exit 1; }
cd librelane/classic
# TritonCTS treats each ICG as a plain sink and never builds a tree on its Q net
# (job 9525: 59 ICGs, 1743 gated flops unbuffered, 12.6 ns skew). Patch a private
# copy of librelane's cts.tcl to hand every ICG Q net to CTS via -clk_nets.
PKG=/usr/local/lib/python3.12/dist-packages/librelane
mkdir -p $WORK/pylib && cp -a $PKG $WORK/pylib/ || exit 1
python3 scripts/patch_cts_icg.py $WORK/pylib/librelane/scripts/openroad/cts.tcl || exit 1
export PYTHONPATH=$WORK/pylib:${PYTHONPATH:-}
LL=/foss/tools/bin/librelane; A="--pdk gf180mcuD --scl gf180mcu_fd_sc_mcu7t5v0"
$LL config_slim.yaml $A --to Yosys.Synthesis --run-tag slim_syn --overwrite || { echo "synth failed"; exit 1; }
SD=runs/slim_syn/06-yosys-synthesis
python3 scripts/tie_icg_te.py $SD/grouper_soc_chip_core.nl.v || exit 1
grep -c "\.TE(" $SD/grouper_soc_chip_core.nl.v
[ -n "${SYNTH_ONLY:-}" ] && { echo "===== synth only done ====="; exit 0; }
$LL config_slim.yaml $A --with-initial-state $SD/state_out.json --from ${FROM_STEP:-Checker.NetlistAssignStatements} \
    ${TO_STEP:+--to $TO_STEP} --run-tag slim --overwrite
echo "===== exit $? ====="
