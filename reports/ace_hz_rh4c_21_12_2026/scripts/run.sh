#!/bin/bash
# Neighbour-relocation DRV fix: changes applied by apply6.tcl, reroute, RCX STA.
source "$(dirname "$0")/env_hdr.sh"
D=$O/${NAME:?}; mkdir -p $D; cp ${CH:?} $D/changes.tcl
ECO_IN_ODB=${IN:?} ECO_OUT_DIR=$D ECO_BUF_PREFIX=${NAME}_buf_ GAP_RADIUS_UM=${GAP_RADIUS_UM:-1} SHIFT_UM=45 VICTIMS=${VICTIMS:?} VICTIM_REACH_UM=${VICTIM_REACH_UM:-45} VICTIM_RADIUS_UM=${VICTIM_RADIUS_UM:-150} $OR $SD/apply6.tcl > $D/apply.log 2>&1 || { tail -20 $D/apply.log; exit 1; }
grep -E '^\[G3\] resized' $D/apply.log | cut -c1-150; grep -c relocated $D/apply.log
echo "route DRC: $(grep -c 'violation type' $D/$TOP.drc); iterations: $(grep -hoE 'Number of violations = [0-9]+' $D/apply.log | awk '{printf "%s ",$5}')"
mkdir -p $D/sta; for c in max_ss_125C_3v00 min_ff_n40C_3v60 nom_tt_025C_3v30; do ECO_IN_ODB=$D/$TOP.odb ECO_CORNER=$c ECO_OUT_DIR=$D/sta $OR $E/rcx_sta.tcl > $D/rcx_sta.$c.log 2>&1; grep ^ECOSTA $D/rcx_sta.$c.log; done
