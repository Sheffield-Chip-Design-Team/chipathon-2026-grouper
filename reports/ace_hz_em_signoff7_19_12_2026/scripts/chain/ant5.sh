#!/bin/bash
# Local run of reports/ace_hz_hzfix_15_12_2026/scripts/chain.sh + chain2.sh on ace_hz_em.
set -o pipefail
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
export PATH=$HOME/Documents/EDAs/tools/librelane-3.1-venv/bin:$PATH
G=/Users/el1mre/Documents/Grouper/build/wt/qspi-int; E=$G/librelane/classic/eco; R=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/librelane/classic/runs/ace_hz_em; O=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_em/out; S=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_em; mkdir -p $O
TOP=grouper_soc_chip_core
# Step numbers shift with the config: find the routed step by name.
DR=$(ls -d $R/*-openroad-detailedrouting 2>/dev/null | tail -1)
export PDK_ROOT=/Users/el1mre/Documents/Grouper/gf180mcu; PDK=$PDK_ROOT/gf180mcuD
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
echo "===== antenna ECO5 on via4fix2 (35 um search)"
ECO_IN_ODB=$O/via4fix2/$TOP.odb ECO_OUT_DIR=$O/ant5 ECO_NAME_BASE=ANTENNA_ECO5 ECO_MAX_DIST_UM=35 bash $E/antenna_eco.sh > $O/ant5.log 2>&1; echo "antenna_eco exit $?"
grep -E 'ECO round|placed|nearest|guides|ANT-000|Number of violations = ' $O/ant5.log | tail -12
