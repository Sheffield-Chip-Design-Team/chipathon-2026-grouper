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
OR="openroad -exit -no_splash -threads $ECO_THREADS"
OR="openroad -exit -no_splash -threads $ECO_THREADS"
sta3() { for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed"
  grep -E '^ECOSTA' $2/rcx_sta.$c.log; done; }
ST="VSS:502.27 VDD:521.43 VSS:819.23 VDD:1136.19 VSS:1155.35 VDD:1453.15"

echo "===== 1. SRAM edge straps + reroute on via4fix5 (= signoff4 input)"
mkdir -p $O/sram1
S_IN=$O/via4fix5/$TOP.odb S_OUT=$O/sram1 S_STRAPS="$ST" S_NETS=$O/sram_dry/nets.txt $OR $E/sram_edge_straps.tcl > $O/sram1/eco.log 2>&1; rc=$?
grep -E '^new |unrouted|ERROR' $O/sram1/eco.log; grep -E 'Number of violations' $O/sram1/eco.log | tail -3; grep -E 'ANT-000' $O/sram1/eco.log | tail -2
[ $rc -eq 0 ] || { echo "ECO failed ($rc)"; exit 1; }
F=$O/sram1
nant=$(grep -E 'ANT-0002\] Found' $O/sram1/eco.log | tail -1 | grep -oE '[0-9]+ net' | grep -oE '[0-9]+')
if [ "${nant:-0}" -gt 0 ]; then
  echo "===== 1b. antenna ECO ($nant nets)"
  ECO_IN_ODB=$F/$TOP.odb ECO_OUT_DIR=$O/ant7 ECO_NAME_BASE=ANTENNA_ECO7 ECO_MAX_DIST_UM=35 bash $E/antenna_eco.sh > $O/ant7.log 2>&1; arc=$?
  tail -2 $O/ant7.log; [ $arc -eq 0 ] || { echo "antenna ECO exit $arc"; exit 1; }
  F=$O/ant7/final
fi

echo "===== 2. RCX STA"; mkdir -p $F/sta; sta3 $F/$TOP.odb $F
echo "===== 3. LibreLane sign-off"
ECO_SIGN_ODB=$F/$TOP.odb ECO_SIGN_BASE=$S/base ECO_SIGN_CFG=config_ace_hz.yaml ECO_SIGN_TAG=ace_hz_em_signoff7   ECO_SIGN_DRC=$F/$TOP.drc SRC=$G LL=librelane bash $S/signoff_eco_local.sh > $O/signoff.log 2>&1; src=$?
echo "signoff_eco exit $src"; tail -4 $O/signoff.log
[ "$(readlink -f $S/run)" = "$S/signoff-ace_hz_em_signoff7/grouper/librelane/classic/runs/ace_hz_em_signoff7" ] || { echo "sign-off did not produce a run"; exit 1; }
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

echo "===== 4. KLayout full deck (the bridges are in the odb, eco/ace_pdn_west.tcl; no GDS bridge script)"
mkdir -p $O/bridges7 $O/drc7
cp $RUN/final/gds/$TOP.gds $O/bridges7/$TOP.gds
klayout -b -zz -r $PDK/libs.tech/klayout/tech/drc/gf180mcu.drc -rd input=$O/bridges7/$TOP.gds -rd topcell=$TOP -rd report=$O/drc7/drc.lyrdb   -rd variant=gf180mcuD -rd decks=all -rd threads=$ECO_THREADS -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd wedge=true   -rd run_mode=deep > $O/drc7/drc.log 2>&1; echo "klayout exit $?"
python3 - $O/drc7/drc.lyrdb <<'PY'
import sys, xml.etree.ElementTree as ET, collections
r = ET.parse(sys.argv[1]).getroot()
n = collections.Counter(i.findtext('category').strip("'") for i in r.iter('item'))
print("KLayout full-deck violations:", sum(n.values()))
for k, v in n.most_common(20): print(f"  {k}: {v}")
PY
echo "===== chain done: signoff $src"
exit $src
