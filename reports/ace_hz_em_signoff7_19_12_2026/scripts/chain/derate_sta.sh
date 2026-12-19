#!/bin/bash
# STA of one layout at all three corners, as signed off (derate factor 1, the
# SDC's integer-division bug) and with the intended 5 % derate.
#   bash derate_sta.sh <odb> <out dir>
K=$(cd "$(dirname "$0")" && pwd); source $K/env_hdr.sh
odb=$1; out=$2; mkdir -p $out
for d in 0 5; do for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_DERATE=$d ECO_IN_ODB=$odb ECO_CORNER=$c ECO_OUT_DIR=$out/d$d/$c $OR $K/rcx_sta_derate.tcl > $out/d$d.$c.log 2>&1 &
done; done; wait
for d in 0 5; do for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  printf "derate %s%%  " $d; grep -E '^ECOSTA rcx' $out/d$d.$c.log || { echo "$c FAILED"; tail -5 $out/d$d.$c.log; }
done; done
