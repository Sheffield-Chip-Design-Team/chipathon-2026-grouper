#!/bin/bash
# DRV pass on the ace_hz_qspi4_signoff layout (runbook stage 3), then chain4 to sign-off 2.
set -o pipefail
S=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi4; source $S/env_hdr.sh
SR=$S/signoff-ace_hz_qspi4_signoff/grouper/librelane/classic/runs/ace_hz_qspi4_signoff
IN=$O/patch/$TOP.odb; D=$O/drv2; mkdir -p $D
export ECO_DPL_FLAGS="-incremental -use_diamond_legalizer" ECO_BUF_PREFIX=drv2_buf_
echo "===== drvfix"
ECO_IN_ODB=$IN ECO_OUT_DIR=$D DRV_SPEF=$SR/final/spef/max/$TOP.max.spef $OR $S/drvfix.tcl > $D/drvfix.log 2>&1 || { tail -20 $D/drvfix.log; exit 1; }
grep -E '^\[DRV\]' $D/drvfix.log | tail -5
echo "===== apply2"
ECO_IN_ODB=$IN ECO_OUT_DIR=$D $OR $S/apply2.tcl > $D/apply2.log 2>&1 || { tail -20 $D/apply2.log; exit 1; }
grep -E '^\[AP\]' $D/apply2.log | tail -4
echo "route DRC after apply2: $(grep -c 'violation type' $D/$TOP.drc)"
DRV_DIR=$D ANT=ant4 ANT_NAME=ANTENNA_ECO4 SIGN_TAG=ace_hz_qspi4_signoff2 bash $S/chain4.sh
