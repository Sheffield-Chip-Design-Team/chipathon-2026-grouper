#!/bin/bash
# Slew/cap ECO driven by sign-off parasitics, on the ANTENNA_ECO3 layout, then sign-off again.
set -o pipefail
S=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi2; source $S/env_hdr.sh
export ECO_DPL_FLAGS="-use_diamond_legalizer"
F0=$(readlink -f $O/ant3/final)
sta3() { for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed"
  grep -E '^ECOSTA' $2/rcx_sta.$c.log; done; }

D=${DRV_DIR:?}; echo "===== A. using $D (route DRC $(grep -c 'violation type' $D/$TOP.drc))"

echo "===== B. antenna ECO (ANTENNA_ECO4)"
ECO_IN_ODB=$D/$TOP.odb ECO_OUT_DIR=$O/${ANT:?} ECO_NAME_BASE=${ANT_NAME:?} bash $E/antenna_eco.sh > $O/${ANT:?}.log 2>&1; arc=$?; echo "antenna ECO exit $arc"
F=$(readlink -f $O/${ANT:?}/final); [ -s $F/$TOP.odb ] || { tail -30 $O/${ANT:?}.log; exit 1; }
[ $arc -eq 0 ] || { echo "antenna ECO left violations or DRC; stopping"; exit 1; }
echo "===== RCX STA"; sta3 $F/$TOP.odb $O/${ANT:?}

echo "===== C. LibreLane sign-off"
ECO_SIGN_ODB=$F/$TOP.odb ECO_SIGN_BASE=$S/base ECO_SIGN_CFG=config_ace_hz.yaml ECO_SIGN_TAG=${SIGN_TAG:?} \
  ECO_SIGN_DRC=$F/$TOP.drc SRC=$G LL=librelane bash $S/signoff_eco_local.sh > $O/${SIGN_TAG}.log 2>&1; src=$?
echo "signoff_eco exit $src"; tail -3 $O/${SIGN_TAG}.log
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
[ $src -eq 0 ] || exit $src

echo "===== D. bridges + KLayout full deck + density"
B=$O/bridges_${SIGN_TAG}; mkdir -p $B $O/drc_${SIGN_TAG}
klayout -b -r $G/librelane/classic/scripts/build_ace_pdn_bridges.py -rd macro_gds=$RUN/final/gds/$TOP.gds \
  -rd template_def=$G/hw/pd/integration/A12/project_defs/ACE/A12_ACE.def -rd output_gds=$B/$TOP.gds > $B/bridges.log 2>&1 || { tail -20 $B/bridges.log; exit 1; }
tail -1 $B/bridges.log
DK=$PDK/libs.tech/klayout/tech/drc
klayout -b -zz -r $DK/gf180mcu.drc -rd input=$B/$TOP.gds -rd topcell=$TOP -rd report=$O/drc_${SIGN_TAG}/drc.lyrdb \
  -rd variant=gf180mcuD -rd decks=all -rd threads=$ECO_THREADS -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd wedge=true \
  -rd run_mode=deep > $O/drc_${SIGN_TAG}/drc.log 2>&1; echo "klayout exit $?"
klayout -b -zz -r $DK/rule_decks/density.drc -rd input=$B/$TOP.gds -rd topcell=$TOP -rd report=$O/drc_${SIGN_TAG}/density.lyrdb -rd thr=8 > $O/drc_${SIGN_TAG}/density.log 2>&1
python3 - $O/drc_${SIGN_TAG}/drc.lyrdb $O/drc_${SIGN_TAG}/density.lyrdb <<'PY'
import sys, xml.etree.ElementTree as ET, collections
for f in sys.argv[1:]:
    n = collections.Counter(i.findtext('category').strip("'") for i in ET.parse(f).getroot().iter('item'))
    print(f.split('/')[-1], "violations:", sum(n.values()), dict(n))
PY
echo "===== chain3 done"
