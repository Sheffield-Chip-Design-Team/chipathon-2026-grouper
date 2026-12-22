#!/bin/bash
# Shared environment of the rh4 ECO chain. Sourced by every script in this folder.
#   G   repo root            SD  this folder (scripts and change lists)
#   S   work folder, default $G/build/pnr_rh4 (RH_WORK overrides); O=$S/out holds every stage's output
#   R   the base LibreLane run, librelane/classic/runs/ace_hz_rh4
#   EDAS  tool install root, default ~/Documents/EDAs (LibreLane 3.1.0rc2, OpenROAD lln-26.4.post5)
set -o pipefail
SD=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); G=$(cd "$SD/../../.." && pwd)
EDAS=${EDAS:-$HOME/Documents/EDAs}
source $EDAS/env.sh >/dev/null 2>&1
export PATH=$EDAS/tools/librelane-3.1-venv/bin:$PATH
export EDA_OPENROAD_ENV=$EDAS/nix/openroad-26q4-ll-env; export PATH=$EDA_OPENROAD_ENV/bin:$PATH   # LibreLane fork lln-26.4.post5
E=$G/librelane/classic/eco; R=$G/librelane/classic/runs/ace_hz_rh4; S=${RH_WORK:-$G/build/pnr_rh4}; O=$S/out; mkdir -p $O
TOP=grouper_soc_chip_core
# Step numbers shift with the config: find the routed step by name.
DR=$(ls -d $R/*-openroad-detailedrouting 2>/dev/null | tail -1)
REPO=$G; . $G/hw/pd/pdk.sh || exit 1; export -n PDK; PDK=$PDK_ROOT/gf180mcuD   # open_pdks gf180mcuD 354ca965
SC=$PDK/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0
IO=$PDK/libs.ref/gf180mcu_fd_io/lib/gf180mcu_fd_io
SRAM=$G/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
RULES=$PDK/libs.tech/librelane/rules.openrcx.gf180mcuD
export ECO_TCL_DIR=$E ECO_THREADS=10 ECO_SDC=$DR/$TOP.sdc
export ECO_LIBS_nom_tt_025C_3v30="${SC}__tt_025C_3v30.lib ${IO}__tt_025C_3v30.lib ${SRAM}__tt_025C_3v30.lib"
export ECO_LIBS_min_ff_n40C_3v60="${SC}__ff_n40C_3v60.lib ${IO}__ff_n40C_3v63.lib ${SRAM}__ff_n40C_3v60.lib"
export ECO_LIBS_max_ss_125C_3v00="${SC}__ss_125C_3v00.lib ${IO}__ss_125C_2v97.lib ${SRAM}__ss_125C_3v00.lib"
export ECO_RCX_RULES_nom_tt_025C_3v30=$RULES.nom ECO_RCX_RULES_min_ff_n40C_3v60=$RULES.min ECO_RCX_RULES_max_ss_125C_3v00=$RULES.max
export ECO_KEEPOUT_X_UM="" ECO_DPL_FLAGS="${ECO_DPL_FLAGS--incremental -use_diamond_legalizer}"
OR="openroad -exit -no_splash -threads $ECO_THREADS"
