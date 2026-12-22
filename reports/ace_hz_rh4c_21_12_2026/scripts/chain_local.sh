#!/bin/bash
# Stage 2: rip the DRC nets, timing ECO, antenna ECO (STOP_AFTER_ANT=1 ends here; the later stages are the rh1 form, unused for rh4).
source "$(dirname "$0")/env_hdr.sh"
OR="openroad -exit -no_splash -threads $ECO_THREADS"
sta3() { for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed"
  grep -E '^ECOSTA' $2/rcx_sta.$c.log; done; }

if [ -z "${SKIP_RIP:-}" ]; then
echo "===== 1. rip"
RIP_IN=$DR/$TOP.odb RIP_OUT=$O/rip RIP_DRC=$DR/$TOP.drc   $OR $SD/rip.tcl > $O/rip.log 2>&1 || { tail -30 $O/rip.log; exit 1; }
grep -E '^(nets from|removed|nets without|FATAL)' $O/rip.log
echo "rip route DRC: $(grep -c 'violation type' $O/rip/drc.rpt)"
fi

if [ -z "${SKIP_TECO:-}" ]; then
echo "===== 2. timing ECO, margin ${M:=4.0}"
export ECO_KC_max_ss_125C_3v00=3.0 ECO_KC_nom_tt_025C_3v30=2.38 ECO_KC_min_ff_n40C_3v60=2.09
ECO_IN_ODB=$O/rip/$TOP.odb ECO_OUT_DIR=$O/teco ECO_ROUNDS=1 ECO_SETUP_MARGIN=$M ECO_BASE_SS_WS=${BASE_SS_WS:?set BASE_SS_WS to the base run max_ss setup worst slack} bash $E/timing_eco.sh > $O/teco.log 2>&1; echo "timing ECO exit $?"
fi
T=$O/teco/r1; [ -s $T/$TOP.odb ] || { tail -30 $O/teco.log; echo "no timing ECO odb"; exit 1; }
cat $O/teco/sta_r1.txt; echo "timing-ECO route DRC: $(grep -c 'violation type' $T/$TOP.drc)"

echo "===== 3. antenna ECO (ANTENNA_ECO2)"
ECO_IN_ODB=$T/$TOP.odb ECO_OUT_DIR=$O/ant ECO_NAME_BASE=ANTENNA_ECO2 bash $E/antenna_eco.sh > $O/ant.log 2>&1; echo "antenna ECO exit $?"
A=$(readlink -f $O/ant/final); [ -s $A/$TOP.odb ] || { tail -30 $O/ant.log; exit 1; }

sta3 $A/$TOP.odb $O/ant
[ -n "${STOP_AFTER_ANT:-}" ] && { echo "stopping after the antenna ECO"; exit 0; }
echo "===== 4. slew ECO"
mkdir -p $O/slew
ECO_IN_ODB=$A/$TOP.odb ECO_OUT_DIR=$O/slew $OR $SD/upsize.tcl > $O/slew/upsize.log 2>&1 || { tail -30 $O/slew/upsize.log; exit 1; }
grep -E '^\[UP\] (iter|resized)' $O/slew/upsize.log
ECO_IN_ODB=$A/$TOP.odb ECO_OUT_DIR=$O/slew $OR $SD/apply.tcl > $O/slew/apply.log 2>&1 || { tail -30 $O/slew/apply.log; exit 1; }
grep -E '^\[AP\]' $O/slew/apply.log | tail -4
echo "slew-ECO route DRC: $(grep -c 'violation type' $O/slew/$TOP.drc)"

echo "===== 5. antenna ECO (ANTENNA_ECO3)"
ECO_IN_ODB=$O/slew/$TOP.odb ECO_OUT_DIR=$O/ant3 ECO_NAME_BASE=ANTENNA_ECO3 bash $E/antenna_eco.sh > $O/ant3.log 2>&1; arc=$?; echo "antenna ECO exit $arc"
F=$(readlink -f $O/ant3/final); [ -s $F/$TOP.odb ] || { tail -30 $O/ant3.log; exit 1; }
[ $arc -eq 0 ] || { echo "antenna ECO left violations or DRC; stopping before sign-off"; exit 1; }
echo "===== RCX STA"; sta3 $F/$TOP.odb $O/ant3

echo "===== 6. LibreLane sign-off"
ECO_SIGN_ODB=$F/$TOP.odb ECO_SIGN_BASE=$S/base ECO_SIGN_CFG=config_ace_hz_rh4.yaml ECO_SIGN_TAG=ace_hz_rh4_signoff   ECO_SIGN_DRC=$F/$TOP.drc SRC=$G LL=$EDAS/bin/librelane-3.1 bash $SD/signoff_eco_local.sh > $O/signoff.log 2>&1; src=$?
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

echo "===== 7. KLayout full deck (the ACE PDN bridges are built in the odb by eco/ace_pdn_west.tcl since 18 Dec 2026)"
mkdir -p $O/bridges $O/drc
cp $RUN/final/gds/$TOP.gds $O/bridges/$TOP.gds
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
