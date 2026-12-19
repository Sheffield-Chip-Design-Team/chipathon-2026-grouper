#!/bin/bash
# resume.sh from global placement, with a density cap on a region (cap.tcl) that
# is in force for global placement only. CAP, SRC, STATE (before global placement),
# TAG, OVR, TO_STEP as in resume.sh / cap.tcl.
set -uo pipefail
export PATH=$PATH:/foss/tools/bin PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
K=/foss/designs/kit; W=/foss/runs/resume; mkdir -p $W/s0 $W/s1; cp -a $SRC/. $W/grouper/ || exit 1; cd $W/grouper/librelane/classic || exit 1
PKG=$(python3 -c 'import librelane, os; print(os.path.dirname(librelane.__file__))') || exit 1
mkdir -p $W/pylib; cp -a $PKG $W/pylib/; python3 scripts/patch_cts_icg.py $W/pylib/librelane/scripts/openroad/cts.tcl || exit 1
export PYTHONPATH=$W/pylib:${PYTHONPATH:-}
OR=/foss/tools/openroad-librelane/bin/openroad
# the state's odb, capped or uncapped, written back as a new state
cap() { local odb; odb=$(python3 -c "import json;print(json.load(open('$1'))['odb'])"); CAP_ODB=$odb CAP_OUT=$2/cap.odb CAP="$3" $OR -exit -no_splash $K/cap.tcl | grep -E 'CAP|rror'
  python3 -c "import json;s=json.load(open('$1'));s['odb']='$2/cap.odb';json.dump(s,open('$2/state.json','w'))"; [ -s $2/cap.odb ]; }
O=(); for o in ${OVR:-}; do O+=(-c "$o"); done
ll() { librelane config_ace_hz.yaml --pdk $PDK --pdk-root $PDK_ROOT --manual-pdk --scl $STD_CELL_LIBRARY ${O[@]+"${O[@]}"} "$@" --overwrite >> /foss/runs/pnr.log 2>&1; }
cap $STATE/state.json $W/s0 "$CAP" || exit 1
ll --with-initial-state $W/s0/state.json --from OpenROAD.GlobalPlacement --to OpenROAD.GlobalPlacement --run-tag ${TAG}_gpl || { tail -20 /foss/runs/pnr.log; exit 1; }
cap $(ls runs/${TAG}_gpl/*-openroad-globalplacement/state_out.json) $W/s1 "" || exit 1
ll --with-initial-state $W/s1/state.json --from Odb.WriteVerilogHeader ${TO_STEP:+--to $TO_STEP} --run-tag $TAG; rc=$?
grep -hE 'GRT-0018|^Total  |RSZ-003[4689]|failed on' runs/$TAG/*-openroad-{globalrouting,repairdesignpostgrt}/*.log; tail -12 /foss/runs/pnr.log | cut -c1-200; echo "exit $rc"; exit $rc
