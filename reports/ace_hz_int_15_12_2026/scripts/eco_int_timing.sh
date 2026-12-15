#!/bin/bash
# Timing ECO on the integration branch's base run, as step 2 of
# reports/ace_hz_eco_15_12_2026/NOTES.md, with the keep-outs widened to every
# Metal2 PDN stripe (18 columns, #46).
#   bash eco_int_timing.sh <routed odb> <out dir>
set -uo pipefail
R=/Users/el1mre/Documents/Grouper
I=$R/build/wt/int
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
LIB=$R/gf180mcu/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
SRAM=$I/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
RCX=$R/gf180mcu/gf180mcuD/libs.tech/librelane
export ECO_IN_ODB=$1 ECO_OUT_DIR=$2
export ECO_SDC=$I/librelane/classic/runs/ace_hz/final/sdc/grouper_soc_chip_core.sdc
[ -f "$ECO_SDC" ] || ECO_SDC=$(ls $I/librelane/classic/runs/ace_hz/*-openroad-stapostpnr/max_ss_125C_3v00/resolved.sdc | tail -1)
export ECO_THREADS=6 ECO_ROUNDS=${ECO_ROUNDS:-1}
export ECO_KEEPOUT_X_UM=""   # stripes come from the db (ECO_BLOCK_M2_STRIPES)
export ECO_LIBS_nom_tt_025C_3v30="$LIB/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib $SRAM/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__tt_025C_3v30.lib"
export ECO_LIBS_min_ff_n40C_3v60="$LIB/gf180mcu_fd_sc_mcu7t5v0__ff_n40C_3v60.lib $SRAM/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__ff_n40C_3v60.lib"
export ECO_LIBS_max_ss_125C_3v00="$LIB/gf180mcu_fd_sc_mcu7t5v0__ss_125C_3v00.lib $SRAM/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__ss_125C_3v00.lib"
export ECO_RCX_RULES_nom_tt_025C_3v30=$RCX/rules.openrcx.gf180mcuD.nom
export ECO_RCX_RULES_min_ff_n40C_3v60=$RCX/rules.openrcx.gf180mcuD.min
export ECO_RCX_RULES_max_ss_125C_3v00=$RCX/rules.openrcx.gf180mcuD.max
export ECO_KC_max_ss_125C_3v00=${ECO_KC_SS:-2.72} ECO_KC_nom_tt_025C_3v30=2.38 ECO_KC_min_ff_n40C_3v60=2.09
rm -rf "$ECO_OUT_DIR"
bash $I/librelane/classic/eco/timing_eco.sh
