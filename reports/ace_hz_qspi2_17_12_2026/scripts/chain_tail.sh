#!/bin/bash
# Local run of reports/ace_hz_hzfix_15_12_2026/scripts/chain.sh + chain2.sh on ace_hz_qspi2.
set -o pipefail
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
export PATH=$HOME/Documents/EDAs/tools/librelane-3.1-venv/bin:$PATH
G=/Users/el1mre/Documents/Grouper/build/wt/qspi-int; E=$G/librelane/classic/eco; R=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/librelane/classic/runs/ace_hz_qspi2; O=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi2/out; S=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi2; mkdir -p $O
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
OR="openroad -exit -no_splash -threads $ECO_THREADS"
sta3() { for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed"
  grep -E '^ECOSTA' $2/rcx_sta.$c.log; done; }

F=$O/patch
echo "===== RCX STA"; sta3 $F/$TOP.odb $O/ant3

echo "===== 6. LibreLane sign-off"
ECO_SIGN_ODB=$F/$TOP.odb ECO_SIGN_BASE=$S/base ECO_SIGN_CFG=config_ace_hz.yaml ECO_SIGN_TAG=ace_hz_qspi2_signoff   ECO_SIGN_DRC=$F/$TOP.drc SRC=$G LL=librelane bash $S/signoff_eco_local.sh > $O/signoff.log 2>&1; src=$?
echo "signoff_eco exit $src"; tail -4 $O/signoff.log
RUN=$(readlink -f $S/run)
python3 - $RUN/final/metrics.json <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
for k in ["timing__setup__ws__corner:max_ss_125C_3v00","timing__setup__ws__corner:nom_tt_025C_3v30","timing__setup__ws__corner:min_ff_n40C_3v60",
  "timing__hold__ws__corner:max_ss_125C_3v00","timing__hold__ws__corner:nom_tt_025C_3v30","timing__hold__ws__corner:min_ff_n40C_3v60",
  "timing__setup_vio__count","timing__hold_vio__count","route__drc_errors","route__antenna_violation__count","antenna__violating__nets",
  "magic__drc_error__count","klayout__drc_error__count","design__lvs_error__count","design__disconnected_pin__count","ir__drop__worst",
  "design__max_slew_violation__count","design__max_cap_violation__count","design__instance__utilization","design__instance__utilization__stdcell"]:
    print(f"SIGNOFF {k} {m.get(k)}")
PY

echo "===== 7. bridges + KLayout full deck"
mkdir -p $O/bridges $O/drc
klayout -b -r $G/librelane/classic/scripts/build_ace_pdn_bridges.py -rd macro_gds=$RUN/final/gds/$TOP.gds   -rd template_def=$G/hw/pd/integration/A12/project_defs/ACE/A12_ACE.def -rd output_gds=$O/bridges/$TOP.gds > $O/bridges/bridges.log 2>&1 || { tail -20 $O/bridges/bridges.log; exit 1; }
tail -3 $O/bridges/bridges.log
klayout -b -zz -r $PDK/libs.tech/klayout/tech/drc/gf180mcu.drc -rd input=$O/bridges/$TOP.gds -rd topcell=$TOP -rd report=$O/drc/drc.lyrdb   -rd variant=gf180mcuD -rd decks=all -rd threads=$ECO_THREADS -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd wedge=true   -rd run_mode=deep > $O/drc/drc.log 2>&1; echo "klayout exit $?"
python3 - $O/drc/drc.lyrdb <<'PY'
import sys, xml.etree.ElementTree as ET, collections
r = ET.parse(sys.argv[1]).getroot()
n = collections.Counter(i.findtext('category').strip("'") for i in r.iter('item'))
print("KLayout full-deck violations:", sum(n.values()))
for k, v in n.most_common(20): print(f"  {k}: {v}")
PY
echo "===== chain done: signoff $src"
exit $src
