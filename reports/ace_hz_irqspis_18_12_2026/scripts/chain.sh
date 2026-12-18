#!/bin/bash
# Cluster version of the ECO chain that produced ace_hz_qspi4_signoff
# (reports/ace_hz_qspi2_17_12_2026/scripts/chain_local.sh), as one SGE job:
#   rip -> timing ECO -> antenna -> slew ECO -> antenna -> RCX STA
#   -> LibreLane sign-off -> PDN bridges -> KLayout full deck
#
# Other jobs' run directories are not mounted, so inputs are staged under
# /foss/designs: KIT (this directory), SRC (the RTL tree PnR ran on), BASE (the
# routed odb/drc/sdc, and the views signoff_eco.sh needs).
#
#   TAG=..  SRC=..  KIT=..  BASE=..  BASE_SS_WS=<extracted max_ss setup>
#   FROM=<stage 1-7>  IN=<dir with the layout FROM starts on>  TO=<stage>
#   M=<timing ECO margin, ns>  RIP=rip_jump.tcl (RIP_JUMPER=1 for jumpers)
# ECO_DPL_FLAGS is empty (the negotiation legaliser) on purpose: kingmohd's
# -use_diamond_legalizer, on this image's OpenROAD (26Q4-407), moved cells up to
# 469 um, +17 % HPWL, and the reroute stuck at 45 k violations (jobs 10725/10726).
set -o pipefail
export PATH=$PATH:/foss/tools/bin
: "${TAG:?}" "${SRC:?}" "${KIT:?}" "${BASE:?}"
FROM=${FROM:-1}; TO=${TO:-7}; O=/foss/runs/eco; mkdir -p $O; TOP=grouper_soc_chip_core
E=$SRC/librelane/classic/eco
PDK=/foss/pdks/gf180mcuD
SC=$PDK/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0
IO=$PDK/libs.ref/gf180mcu_fd_io/lib/gf180mcu_fd_io
SRAM=$SRC/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
RULES=$PDK/libs.tech/librelane/rules.openrcx.gf180mcuD
export ECO_TCL_DIR=$E ECO_THREADS=${ECO_THREADS:-8} ECO_SDC=$BASE/$TOP.sdc
lib() { [ -f "$1" ] && echo "$1" || echo "$1.gz"; }
export ECO_LIBS_nom_tt_025C_3v30="${SC}__tt_025C_3v30.lib $(lib ${IO}__tt_025C_3v30.lib) ${SRAM}__tt_025C_3v30.lib"
export ECO_LIBS_min_ff_n40C_3v60="${SC}__ff_n40C_3v60.lib $(lib ${IO}__ff_n40C_3v63.lib) ${SRAM}__ff_n40C_3v60.lib"
export ECO_LIBS_max_ss_125C_3v00="${SC}__ss_125C_3v00.lib $(lib ${IO}__ss_125C_2v97.lib) ${SRAM}__ss_125C_3v00.lib"
export ECO_RCX_RULES_nom_tt_025C_3v30=$RULES.nom ECO_RCX_RULES_min_ff_n40C_3v60=$RULES.min ECO_RCX_RULES_max_ss_125C_3v00=$RULES.max
export ECO_KEEPOUT_X_UM="" ECO_DPL_FLAGS="${ECO_DPL_FLAGS-}"
export ECO_SLEW_MARGIN=${ECO_SLEW_MARGIN:-0} ECO_CAP_MARGIN=${ECO_CAP_MARGIN:-0}
OR="openroad -exit -no_splash -threads $ECO_THREADS"
run() { [ $1 -ge $FROM ] && [ $1 -le $TO ]; }
ndrc() { grep -c 'violation type' $1; }
sta3() { mkdir -p $2; for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ( ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed" ) & done; wait
  grep -h '^ECOSTA' $2/rcx_sta.*.log; }
CUR=${IN:-$BASE}

if run 0; then echo "===== 0. base STA"; sta3 $CUR/$TOP.odb $O/base_sta; fi

if run 1; then echo "===== 1. rip"; mkdir -p $O/rip
  RIP_IN=$CUR/$TOP.odb RIP_OUT=$O/rip RIP_DRC=$CUR/$TOP.drc $OR $KIT/${RIP:-rip_jump.tcl} > $O/rip.log 2>&1 || { tail -30 $O/rip.log; exit 1; }
  grep -E '^(nets from|removed|nets without|FATAL)' $O/rip.log; cp $O/rip/drc.rpt $O/rip/$TOP.drc
  echo "rip route DRC: $(ndrc $O/rip/drc.rpt)"; CUR=$O/rip; fi

if run 2; then echo "===== 2. timing ECO, margin ${M:=4.0}"
  [ -n "${BASE_SS_WS:-}" ] || { sta3 $CUR/$TOP.odb $O/pre_teco; BASE_SS_WS=$(sed -n 's/.*setup_ws *\([-0-9.]*\).*/\1/p' $O/pre_teco/rcx_sta.max_ss_125C_3v00.log | head -1); echo "BASE_SS_WS=$BASE_SS_WS"; [ -n "$BASE_SS_WS" ] || exit 1; }
  ECO_KC_max_ss_125C_3v00=3.0 ECO_KC_nom_tt_025C_3v30=2.38 ECO_KC_min_ff_n40C_3v60=2.09 \
  ECO_IN_ODB=$CUR/$TOP.odb ECO_OUT_DIR=$O/teco ECO_ROUNDS=1 ECO_SETUP_MARGIN=$M ECO_BASE_SS_WS=$BASE_SS_WS \
    bash $E/timing_eco.sh > $O/teco.log 2>&1; echo "timing ECO exit $?"
  [ -s $O/teco/r1/$TOP.odb ] || { tail -30 $O/teco.log; echo "no timing ECO odb"; exit 1; }
  cat $O/teco/sta_r1.txt; CUR=$O/teco/r1; echo "timing-ECO route DRC: $(ndrc $CUR/$TOP.drc)"; fi

ant() { echo "===== $1. antenna ECO ($3)"
  ECO_IN_ODB=$CUR/$TOP.odb ECO_OUT_DIR=$O/$2 ECO_NAME_BASE=$3 bash $E/antenna_eco.sh > $O/$2.log 2>&1; arc=$?
  echo "antenna ECO exit $arc"; tail -1 $O/$2.log
  local f; f=$(readlink -f $O/$2/final); [ -s $f/$TOP.odb ] || { tail -30 $O/$2.log; exit 1; }
  # No report means nothing was rerouted. An empty one means 0 errors: keep that layout.
  [ -e $f/$TOP.drc ] || { mkdir -p $O/$2/same; cp $CUR/$TOP.{odb,drc} $O/$2/same/; f=$O/$2/same; }; CUR=$f; }

if run 3; then ant 3 ant2 ${ANT2_NAME:-ANTENNA_ECO2}; fi

if run 4; then echo "===== 4. slew ECO"; mkdir -p $O/slew
  ECO_IN_ODB=$CUR/$TOP.odb ECO_OUT_DIR=$O/slew $OR $KIT/upsize.tcl > $O/slew/upsize.log 2>&1 || { tail -30 $O/slew/upsize.log; exit 1; }
  grep -E '^\[UP\] (iter|resized|setup (iter|upsized)|setup: nothing)' $O/slew/upsize.log
  ECO_IN_ODB=$CUR/$TOP.odb ECO_OUT_DIR=$O/slew $OR $KIT/apply.tcl > $O/slew/apply.log 2>&1 || { tail -30 $O/slew/apply.log; exit 1; }
  grep -E '^\[AP\]' $O/slew/apply.log | tail -4; CUR=$O/slew; echo "slew-ECO route DRC: $(ndrc $CUR/$TOP.drc)"; fi

if run 5; then ant 5 ant3 ${ANT3_NAME:-ANTENNA_ECO3}; echo "===== RCX STA"; sta3 $CUR/$TOP.odb $O/ant3; grep -A3 'violation type' $CUR/$TOP.drc | head -20
  # antenna_eco.sh reports route DRC 0 when it had nothing to reroute: count the
  # layout's own report (job 10757 had 8 shorts and still passed here).
  echo "final route DRC: $(ndrc $CUR/$TOP.drc)"
  if [ $arc -ne 0 ] || [ "$(ndrc $CUR/$TOP.drc)" != 0 ]; then mkdir -p $O/out; cp -L $CUR/$TOP.{odb,drc} $O/out/; echo "antenna or route DRC left; stopping before sign-off"; exit 1; fi; fi

rc=0
if run 6; then echo "===== 6. LibreLane sign-off"
  ECO_SIGN_ODB=$CUR/$TOP.odb ECO_SIGN_BASE=$BASE ECO_SIGN_CFG=config_ace_hz.yaml ECO_SIGN_TAG=$TAG ECO_SIGN_DRC=$CUR/$TOP.drc \
    LL=/foss/tools/bin/librelane bash $E/signoff_eco.sh > $O/signoff.log 2>&1; rc=$?
  echo "signoff_eco exit $rc"; tail -5 $O/signoff.log
  python3 - $(readlink -f /foss/runs/run)/final/metrics.json <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
C = ["max_ss_125C_3v00", "nom_tt_025C_3v30", "min_ff_n40C_3v60"]
for k in [f"timing__{a}__ws__corner:{c}" for a in ("setup", "hold") for c in C] + [
  "timing__setup_vio__count","timing__hold_vio__count","route__drc_errors","route__antenna_violation__count","antenna__violating__nets",
  "magic__drc_error__count","klayout__drc_error__count","design__lvs_error__count","design__xor_difference__count","design__power_grid_violation__count",
  "design__disconnected_pin__count","ir__drop__worst","design__max_slew_violation__count","design__max_cap_violation__count",
  "design__instance__utilization","design__instance__utilization__stdcell","design__instance__count"]:
    print(f"SIGNOFF {k} {m.get(k)}")
PY
fi

if run 7; then echo "===== 7. bridges + KLayout full deck"; RUN=$(readlink -f /foss/runs/run); mkdir -p $O/bridges $O/drc
  klayout -b -r $SRC/librelane/classic/scripts/build_ace_pdn_bridges.py -rd macro_gds=$RUN/final/gds/$TOP.gds \
    -rd template_def=$SRC/hw/pd/integration/A12/project_defs/ACE/A12_ACE.def -rd output_gds=$O/bridges/$TOP.gds > $O/bridges/bridges.log 2>&1 || { tail -20 $O/bridges/bridges.log; exit 1; }
  tail -3 $O/bridges/bridges.log
  klayout -b -zz -r $PDK/libs.tech/klayout/tech/drc/gf180mcu.drc -rd input=$O/bridges/$TOP.gds -rd topcell=$TOP -rd report=$O/drc/drc.lyrdb \
    -rd variant=gf180mcuD -rd decks=all -rd threads=$ECO_THREADS -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd wedge=true \
    -rd run_mode=deep > $O/drc/drc.log 2>&1; echo "klayout exit $?"
  python3 - $O/drc/drc.lyrdb <<'PY'
import sys, xml.etree.ElementTree as ET, collections
r = ET.parse(sys.argv[1]).getroot()
n = collections.Counter(i.findtext('category').strip("'") for i in r.iter('item'))
print("KLayout full-deck violations:", sum(n.values()))
for k, v in n.most_common(20): print(f"  {k}: {v}")
PY
  echo "bridged GDS sha256: $(sha256sum $O/bridges/$TOP.gds | cut -d' ' -f1)"; fi
mkdir -p $O/out; cp -L $CUR/$TOP.{odb,drc} $O/out/ 2>/dev/null
echo "===== chain done: exit $rc"; exit $rc
