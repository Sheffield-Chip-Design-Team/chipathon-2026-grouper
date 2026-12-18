#!/bin/bash
# Run the layout from a staged state (stage_state.py), from a given step, with
# config overrides, e.g. another post-GRT repair margin:
#   SRC=.. STATE=/foss/designs/state_l7 TAG=ace_l7_m15 FROM_STEP=OpenROAD.RepairDesignPostGRT \
#     OVR="GRT_DESIGN_REPAIR_MAX_SLEW_PCT=15 GRT_DESIGN_REPAIR_MAX_CAP_PCT=15" resume.sh
# Same environment as pnr_slim.sh.
set -uo pipefail
export PATH=$PATH:/foss/tools/bin PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
W=/foss/runs/resume; mkdir -p $W; cp -a $SRC/. $W/grouper/ || exit 1; cd $W/grouper/librelane/classic || exit 1
PKG=$(python3 -c 'import librelane, os; print(os.path.dirname(librelane.__file__))') || exit 1
mkdir -p $W/pylib; cp -a $PKG $W/pylib/; python3 scripts/patch_cts_icg.py $W/pylib/librelane/scripts/openroad/cts.tcl || exit 1
export PYTHONPATH=$W/pylib:${PYTHONPATH:-}
# LibreLane takes one -c per override
O=(); for o in ${OVR:-}; do O+=(-c "$o"); done
librelane config_ace_hz.yaml --pdk $PDK --pdk-root $PDK_ROOT --manual-pdk --scl $STD_CELL_LIBRARY ${O[@]+"${O[@]}"} \
  --with-initial-state $STATE/state.json --from $FROM_STEP ${TO_STEP:+--to $TO_STEP} --run-tag $TAG --overwrite > /foss/runs/pnr.log 2>&1; rc=$?
grep -hE 'RSZ-003[4689]|DPL-|verlap' runs/$TAG/*repairdesignpostgrt*/*.log | tail -12; tail -20 /foss/runs/pnr.log | cut -c1-200; echo "exit $rc"; exit $rc
