#!/bin/bash
# Stage 5: SRAM edge straps, reroute, RCX STA, LibreLane sign-off (tag ace_hz_rh4b), KLayout full deck.
# SRAM_IN=<dir holding the antenna-clean odb>, here $O/ant3/final.
source "$(dirname "$0")/env_hdr.sh"
OR="openroad -exit -no_splash -threads $ECO_THREADS"
OR="openroad -exit -no_splash -threads $ECO_THREADS"
sta3() { for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$1 ECO_CORNER=$c ECO_OUT_DIR=$2/sta $OR $E/rcx_sta.tcl > $2/rcx_sta.$c.log 2>&1 || echo "rcx_sta $c failed"
  grep -E '^ECOSTA' $2/rcx_sta.$c.log; done; }
ST="VSS:502.27 VDD:521.43 VSS:819.23 VDD:1136.19 VSS:1155.35 VDD:1453.15"

IN=$(readlink -f ${SRAM_IN:-$O/ant4/final})/$TOP.odb   # rh1: the setup-fix output
echo "===== 0. dry run: strap shapes and the signal nets they hit"
mkdir -p $O/sramb_dry
S_IN=$IN S_OUT=$O/sramb_dry S_STRAPS="$ST" S_DRY=1 $OR $E/sram_edge_straps.tcl > $O/sramb_dry/eco.log 2>&1 || { tail -20 $O/sramb_dry/eco.log; exit 1; }
grep -E '^new |ERROR' $O/sramb_dry/eco.log
python3 $E/channel_hits_m4.py $O/sramb_dry/$TOP.def $O/sramb_dry/new_shapes.txt > $O/sramb_dry/nets.txt || exit 1
echo "nets to reroute: $(wc -w < $O/sramb_dry/nets.txt)"
echo "===== 1. SRAM edge straps + reroute"
mkdir -p $O/sramb1
S_IN=$IN S_OUT=$O/sramb1 S_STRAPS="$ST" S_NETS=$O/sramb_dry/nets.txt $OR $E/sram_edge_straps.tcl > $O/sramb1/eco.log 2>&1; rc=$?
grep -E '^new |unrouted|ERROR' $O/sramb1/eco.log; grep -E 'Number of violations' $O/sramb1/eco.log | tail -3; grep -E 'ANT-000' $O/sramb1/eco.log | tail -2
[ $rc -eq 0 ] || { echo "ECO failed ($rc)"; exit 1; }
F=$O/sramb1
nant=$(grep -E 'ANT-0002\] Found' $O/sramb1/eco.log | tail -1 | grep -oE '[0-9]+ net' | grep -oE '[0-9]+')
if [ "${nant:-0}" -gt 0 ]; then
  echo "===== 1b. antenna ECO ($nant nets)"
  ECO_IN_ODB=$F/$TOP.odb ECO_OUT_DIR=$O/ant7b ECO_NAME_BASE=ANTENNA_ECO7B ECO_MAX_DIST_UM=35 bash $E/antenna_eco.sh > $O/ant7b.log 2>&1; arc=$?
  tail -2 $O/ant7b.log; [ $arc -eq 0 ] || { echo "antenna ECO exit $arc"; exit 1; }
  F=$O/ant7b/final
fi

echo "===== 2. RCX STA"; mkdir -p $F/sta; sta3 $F/$TOP.odb $F
echo "===== 3. LibreLane sign-off"
ECO_SIGN_ODB=$F/$TOP.odb ECO_SIGN_BASE=$S/base ECO_SIGN_CFG=config_ace_hz_rh4.yaml ECO_SIGN_TAG=ace_hz_rh4b   ECO_SIGN_DRC=$F/$TOP.drc SRC=$G LL=$EDAS/bin/librelane-3.1 bash $SD/signoff_eco_local.sh > $O/signoff_rh4b.log 2>&1; src=$?
echo "signoff_eco exit $src"; tail -4 $O/signoff_rh4b.log
[ "$(readlink -f $S/run)" = "$S/signoff-ace_hz_rh4b/grouper/librelane/classic/runs/ace_hz_rh4b" ] || { echo "sign-off did not produce a run"; exit 1; }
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
mkdir -p $O/bridges_rh4b $O/drc_rh4b
cp $RUN/final/gds/$TOP.gds $O/bridges_rh4b/$TOP.gds
klayout -b -zz -r $PDK/libs.tech/klayout/tech/drc/gf180mcu.drc -rd input=$O/bridges_rh4b/$TOP.gds -rd topcell=$TOP -rd report=$O/drc_rh4b/drc.lyrdb   -rd variant=gf180mcuD -rd decks=all -rd threads=$ECO_THREADS -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd wedge=true   -rd run_mode=deep > $O/drc_rh4b/drc.log 2>&1; echo "klayout exit $?"
python3 - $O/drc_rh4b/drc.lyrdb <<'PY'
import sys, xml.etree.ElementTree as ET, collections
r = ET.parse(sys.argv[1]).getroot()
n = collections.Counter(i.findtext('category').strip("'") for i in r.iter('item'))
print("KLayout full-deck violations:", sum(n.values()))
for k, v in n.most_common(20): print(f"  {k}: {v}")
PY
echo "===== chain done: signoff $src"
exit $src
