#!/bin/bash
# One relocation pass over every slew/cap driver drvfix proposes: PREV=<dir with odb + sta/> NAME=<new dir>
source "$(dirname "$0")/env_hdr.sh"
P=$O/${PREV:?}; D=$O/${NAME:?}; mkdir -p $D/pre
ECO_IN_ODB=$P/$TOP.odb ECO_OUT_DIR=$D/pre DRV_SPEF=$P/sta/$TOP.max_ss_125C_3v00.spef $OR $SD/drvfix.tcl > $D/pre/drvfix.log 2>&1 || { tail -5 $D/pre/drvfix.log; exit 1; }
grep '^resize' $D/pre/changes.tcl > $D/pre/resizes.tcl; echo "drvfix: $(wc -l < $D/pre/changes.tcl) changes, $(wc -l < $D/pre/resizes.tcl) resizes"
IN=$P/$TOP.odb SPEFF=$P/sta/$TOP.max_ss_125C_3v00.spef OUTF=$D/pre/risk.txt bash $SD/risk.sh > /dev/null 2>&1
awk '$3>10 && $3<1e8 && $4<2.0 && $5<2.5 && $6<=8 && $7==0 {print $1}' $D/pre/risk.txt > $D/pre/lowrisk.txt; echo "low-risk cells: $(wc -l < $D/pre/lowrisk.txt)"
NAME=$NAME CH=$D/pre/${CHF:-resizes.tcl} IN=$P/$TOP.odb VICTIMS=$D/pre/lowrisk.txt bash $SD/run.sh
