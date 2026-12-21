#!/bin/bash
# Stage 4: antenna ECO after the three slew/cap passes, then RCX STA.
source "$(dirname "$0")/env_hdr.sh"
ECO_IN_ODB=$O/d3/$TOP.odb ECO_OUT_DIR=$O/ant3 ECO_NAME_BASE=ANTENNA_ECO3 bash $E/antenna_eco.sh > $O/ant3.log 2>&1; echo "antenna ECO exit $?"
tail -2 $O/ant3.log; F=$(readlink -f $O/ant3/final); cat $F/$TOP.drc | head -6
mkdir -p $O/ant3/sta; for c in max_ss_125C_3v00 min_ff_n40C_3v60 nom_tt_025C_3v30; do ECO_IN_ODB=$F/$TOP.odb ECO_CORNER=$c ECO_OUT_DIR=$O/ant3/sta $OR $E/rcx_sta.tcl > $O/ant3/rcx_sta.$c.log 2>&1; grep ^ECOSTA $O/ant3/rcx_sta.$c.log; done
