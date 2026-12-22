#!/bin/bash
# The whole rh4c build: full flow, ECO chain to the antenna stage, three slew/cap passes with relocation
# (90 um cap), antenna ECO, SRAM edge straps and sign-off (rh4b), slew and hold ECO and sign-off (rh4c).
# CTS_MACRO_BUF comes from the config's "# pnr_slim: CTS_MACRO_BUF=" line.
source "$(dirname "$0")/env_hdr.sh"; cd $G
CFG=config_ace_hz_rh4.yaml TAG=ace_hz_rh4 bash $SD/flow.sh > $S/flow.log 2>&1; echo "flow rc $?"; grep -c 'CTS: macro' librelane/classic/runs/ace_hz_rh4/*-openroad-cts/openroad-cts.log
bash $SD/01_base_prep.sh > $O/base_prep.log 2>&1 || { tail -20 $O/base_prep.log; exit 1; }; grep -E '^ECOSTA' $O/base_prep.log
WS=$(awk '/^ECOSTA/ && /max_ss/ {for(i=1;i<=NF;i++) if($i=="setup_ws") print $(i+1)}' $O/base_prep.log | head -1)
STOP_AFTER_ANT=1 BASE_SS_WS=$WS ECO_DPL_FLAGS="-use_diamond_legalizer" ECO_SLEW_MARGIN=0 ECO_CAP_MARGIN=0 bash $SD/chain_local.sh > $O/chain.log 2>&1; echo "chain rc=$?"; grep -E '^=====|ECOSTA|exit|DRC' $O/chain.log
A=$(readlink -f $O/ant/final); ln -sf $A/$TOP.odb $O/a0/; ln -sfn $O/ant/sta $O/a0/sta
export VICTIM_RADIUS_UM=90 GAP_RADIUS_UM=30 CHF=changes.tcl
for p in "a0 d1" "d1 d2" "d2 d3"; do set -- $p; PREV=$1 NAME=$2 bash $SD/next.sh 2>&1 | grep -E '^drvfix|resized in place|route DRC|ECOSTA'; done
grep -E 'u_sram_macro/CLK|clkbuf_leaf.*clk_soc/Z' $O/d3/sta/drv.max_ss_125C_3v00.rpt | awk '$NF=="(VIOLATED)"' | head -8
echo "===== antenna ECO after the passes"; bash $SD/ant_d3.sh 2>&1 | grep -vE '^PDK'
echo "===== rh4b: SRAM edge straps and sign-off"; SRAM_IN=$O/ant3/final bash $SD/rh4b.sh > $O/chain_rh4b.log 2>&1; echo "rh4b rc=$?"
echo "===== rh4c: slew and hold ECO, sign-off"; bash $SD/h1.sh && bash $SD/rh4c.sh > $O/chain_rh4c.log 2>&1; echo "rh4c rc=$?"
