#!/bin/bash
# Slew-only DRV pass on the ace_hz_qspi4_signoff layout, then chain4 to sign-off 2.
set -o pipefail
S=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi4; source $S/env_hdr.sh
SR=$S/signoff-ace_hz_qspi4_signoff/grouper/librelane/classic/runs/ace_hz_qspi4_signoff
IN=$O/patch/$TOP.odb; D=$O/drv4; mkdir -p $D
export ECO_DPL_FLAGS="-use_diamond_legalizer" ECO_BUF_PREFIX=drv2_buf_
# changes.tcl: the slew fixes from out/drv2 only (48 resizes, 1 buf_8); the
# 165-buffer set failed incremental legalisation (DPL-0036) on a CTS buffer.
echo "===== apply2 (slew fixes only, full diamond legaliser)"
ECO_IN_ODB=$IN ECO_OUT_DIR=$D $OR $S/apply2.tcl > $D/apply2.log 2>&1 || { tail -20 $D/apply2.log; exit 1; }
grep -E '^\[AP\]' $D/apply2.log | tail -4
echo "route DRC after apply2: $(grep -c 'violation type' $D/$TOP.drc)"
DRV_DIR=$D ANT=ant4 ANT_NAME=ANTENNA_ECO4 SIGN_TAG=ace_hz_qspi4_signoff2 bash $S/chain4.sh
