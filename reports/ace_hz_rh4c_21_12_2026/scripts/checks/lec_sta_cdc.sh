#!/bin/bash
# LEC against the RTL, timing under extra derate, clock/reset trace and CDC, on the rh4c views.
# Needs the synth-only run librelane/classic/runs/ace_hz_rh4_syn (flow.sh makes it).
source "$(dirname "$0")/common.sh"; cd $G; mkview
echo "===== LEC"; SYN_DIR=$G/librelane/classic/runs/ace_hz_rh4_syn/06-yosys-synthesis bash hw/pd/lec/run_lec.sh $VIEW $W/lec > $W/lec.log 2>&1; echo "lec rc=$?"; tail -3 $W/lec.log
echo "===== derate STA"; bash hw/pd/checks/run_sta_derate.sh $VIEW $W/sta_derate > $W/derate.log 2>&1; echo "rc=$?"; grep -E 'DERATE' $W/derate.log
echo "===== clock/reset trace + CDC"; bash hw/pd/checks/run_rst_clk_cdc.sh $VIEW/final/nl/$TOP.nl.v > $W/cdc.log 2>&1; echo "rc=$?"; tail -8 $W/cdc.log
git checkout -- sw/boot
