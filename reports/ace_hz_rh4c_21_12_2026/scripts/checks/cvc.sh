#!/bin/bash
# CVC with the full SDF on the rh4c netlist: zero delay, both timed corners, and the two negative
# controls. run_cvc.sh reads <repo>/final, so it runs in a copy of hw/ beside the rh4c nl and sdf,
# with the SDF diagnostics accepted for this netlist (sdf_allowlist_rh4c.txt).
source "$(dirname "$0")/common.sh"
V=$W/cvc_view; rm -rf $V; mkdir -p $V/final $V/build
cp -R $G/hw $V/ && cp -R $F/nl $F/sdf $V/final/ || exit 1
for e in ip sw; do ln -s $G/$e $V/; done
cp $CD/sdf_allowlist_rh4c.txt $V/hw/pd/gl/cvc/sdf_allowlist.txt
cd $V; bash $V/hw/pd/gl/cvc/run_cvc.sh zd max_ss_125C_3v00 min_ff_n40C_3v60 neg badsdf > $W/cvc.log 2>&1; rc=$?
tail -6 $W/cvc.log | cut -c1-260; echo "cvc rc=$rc"; exit $rc
