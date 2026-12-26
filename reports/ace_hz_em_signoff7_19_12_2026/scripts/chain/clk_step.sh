#!/bin/bash
S=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_em; source $S/env_hdr.sh >/dev/null 2>&1
sta3() { for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed"
  grep -E '^ECOSTA' $2/rcx_sta.$c.log; done; }
export ECO_DPL_FLAGS="-incremental -use_diamond_legalizer"
echo "===== STA after data DRV"; sta3 $O/drv/$TOP.odb $O/drv
mkdir -p $O/clk; s=$(date +%s)
ECO_IN_ODB=$O/drv/$TOP.odb ECO_OUT_DIR=$O/clk CLK_LIST=$O/drv/clk_list.txt CLK_TARGET=0.16 $OR $S/clkclone.tcl > $O/clk/clkclone.log 2>&1
echo "clkclone rc=$? $(( ($(date +%s)-s)/60 ))min"
grep -E '^\[CK\] (clones|upsize)|DPL-0036|cannot|missing' $O/clk/clkclone.log | head
echo "route iters: $(grep -hoE 'Number of violations = [0-9]+' $O/clk/clkclone.log | awk '{print $5}' | tr '\n' ' ')"
echo "route DRC $(grep -c 'violation type' $O/clk/$TOP.drc 2>/dev/null)"
grep -E 'Found [0-9]+ (net|pin) violations' $O/clk/clkclone.log | tail -2
[ -s $O/clk/$TOP.odb ] && { echo "===== STA after clock cloning"; sta3 $O/clk/$TOP.odb $O/clk; }
