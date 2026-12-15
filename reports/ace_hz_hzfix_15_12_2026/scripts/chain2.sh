#!/bin/bash
# ti-hzfix, second half of kingmohd's ECO chain (reports/ace_hz_int_15_12_2026/NOTES.md
# steps 6-10), on the output of job 10440 (rip -> timing ECO margin 4.0 -> antenna ECO):
#   6. slew ECO (upsize.tcl on the RCX estimate, then apply.tcl + ECO detailed_route)
#   7. antenna ECO (ANTENNA_ECO3)
#      RCX STA, 3 corners
#   8+9. signoff_eco.sh: DEF round trip, re-tie power, strip obstructions,
#      LibreLane from OpenROAD.CheckAntennas-1 with route DRC from step 7's report
#   10. PDN bridges on the sign-off GDS, then the KLayout full deck on the bridged GDS
# Results under /foss/runs/hzeco2.
set -o pipefail
export PATH=$PATH:/foss/tools/bin
G=/foss/designs/grouper; E=$G/librelane/classic/eco; I=/foss/designs/in10440
O=/foss/runs/hzeco2; mkdir -p $O
TOP=grouper_soc_chip_core
PDK=/foss/pdks/gf180mcuD
SC=$PDK/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0
IO=$PDK/libs.ref/gf180mcu_fd_io/lib/gf180mcu_fd_io
SRAM=$G/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
RULES=$PDK/libs.tech/librelane/rules.openrcx.gf180mcuD
export ECO_TCL_DIR=$E ECO_THREADS=${ECO_THREADS:-6} ECO_SDC=/foss/designs/base/$TOP.sdc
export ECO_LIBS_nom_tt_025C_3v30="${SC}__tt_025C_3v30.lib ${IO}__tt_025C_3v30.lib.gz ${SRAM}__tt_025C_3v30.lib"
export ECO_LIBS_min_ff_n40C_3v60="${SC}__ff_n40C_3v60.lib ${IO}__ff_n40C_3v63.lib.gz ${SRAM}__ff_n40C_3v60.lib"
export ECO_LIBS_max_ss_125C_3v00="${SC}__ss_125C_3v00.lib ${IO}__ss_125C_2v97.lib.gz ${SRAM}__ss_125C_3v00.lib"
export ECO_RCX_RULES_nom_tt_025C_3v30=$RULES.nom ECO_RCX_RULES_min_ff_n40C_3v60=$RULES.min ECO_RCX_RULES_max_ss_125C_3v00=$RULES.max
export ECO_KEEPOUT_X_UM=""
OR="openroad -exit -no_splash -threads $ECO_THREADS"

echo "===== 6. slew ECO"
mkdir -p $O/slew
ECO_IN_ODB=$I/$TOP.odb ECO_OUT_DIR=$O/slew $OR /foss/designs/upsize.tcl > $O/slew/upsize.log 2>&1 \
  || { tail -30 $O/slew/upsize.log; exit 1; }
grep -E '^\[UP\] (iter|resized)' $O/slew/upsize.log
ECO_IN_ODB=$I/$TOP.odb ECO_OUT_DIR=$O/slew $OR /foss/designs/apply.tcl > $O/slew/apply.log 2>&1 \
  || { tail -30 $O/slew/apply.log; exit 1; }
grep -E '^\[AP\]|DRT-0199|Found [0-9]+ (net|pin)' $O/slew/apply.log | tail -8
[ -s $O/slew/$TOP.odb ] || { echo "no slew ECO odb"; exit 1; }
echo "slew-ECO route DRC: $(grep -c 'violation type' $O/slew/$TOP.drc)"

echo "===== 7. antenna ECO"
ECO_IN_ODB=$O/slew/$TOP.odb ECO_OUT_DIR=$O/ant3 ECO_NAME_BASE=ANTENNA_ECO3 bash $E/antenna_eco.sh; arc=$?
echo "antenna ECO exit $arc"
F=$(readlink -f $O/ant3/final)
[ -s $F/$TOP.odb ] || { echo "no antenna ECO odb"; exit 1; }
[ $arc -eq 0 ] || { echo "antenna ECO left violations or DRC; stopping before sign-off"; exit 1; }

echo "===== RCX STA"
for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$F/$TOP.odb ECO_CORNER=$c ECO_OUT_DIR=$O/ant3/sta \
    $OR $E/rcx_sta.tcl > $O/ant3/rcx_sta.$c.log 2>&1 || { echo "rcx_sta $c failed"; tail -20 $O/ant3/rcx_sta.$c.log; }
  grep -E '^ECOSTA' $O/ant3/rcx_sta.$c.log
done

echo "===== 8+9. LibreLane sign-off"
ECO_SIGN_ODB=$F/$TOP.odb ECO_SIGN_BASE=/foss/designs/base ECO_SIGN_CFG=config_ace_hz.yaml \
  ECO_SIGN_TAG=ace_hz_hzfix_signoff ECO_SIGN_DRC=$F/$TOP.drc SRC=$G LL=/foss/tools/bin/librelane \
  bash $E/signoff_eco.sh > $O/signoff.log 2>&1; src=$?
echo "signoff_eco exit $src"; tail -5 $O/signoff.log
RUN=$(readlink -f /foss/runs/run)
python3 - $RUN/final/metrics.json <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
keys = ["timing__setup__ws__corner:max_ss_125C_3v00", "timing__setup__ws__corner:nom_tt_025C_3v30",
        "timing__setup__ws__corner:min_ff_n40C_3v60", "timing__hold__ws__corner:max_ss_125C_3v00",
        "timing__hold__ws__corner:nom_tt_025C_3v30", "timing__hold__ws__corner:min_ff_n40C_3v60",
        "timing__setup_vio__count", "timing__hold_vio__count", "route__drc_errors",
        "route__antenna_violation__count", "antenna__violating__nets", "magic__drc_error__count",
        "klayout__drc_error__count", "design__lvs_error__count", "design__disconnected_pin__count",
        "ir__drop__worst", "design__max_slew_violation__count", "design__max_cap_violation__count",
        "design__instance__utilization"]
for k in keys: print(f"SIGNOFF {k} {m.get(k)}")
PY

echo "===== 10. bridges + KLayout full deck"
mkdir -p $O/bridges $O/drc
klayout -b -r $G/librelane/classic/scripts/build_ace_pdn_bridges.py \
  -rd macro_gds=$RUN/final/gds/$TOP.gds \
  -rd template_def=$G/hw/pd/integration/A12/project_defs/ACE/A12_ACE.def \
  -rd output_gds=$O/bridges/$TOP.gds > $O/bridges/bridges.log 2>&1 || { tail -20 $O/bridges/bridges.log; exit 1; }
tail -3 $O/bridges/bridges.log
klayout -b -zz -r $PDK/libs.tech/klayout/tech/drc/gf180mcu.drc \
  -rd input=$O/bridges/$TOP.gds -rd topcell=$TOP -rd report=$O/drc/drc.lyrdb \
  -rd variant=gf180mcuD -rd decks=all -rd threads=$ECO_THREADS \
  -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd wedge=true \
  -rd run_mode=deep > $O/drc/drc.log 2>&1
echo "klayout exit $?"
python3 - $O/drc/drc.lyrdb <<'PY'
import sys, xml.etree.ElementTree as ET, collections
r = ET.parse(sys.argv[1]).getroot()
n = collections.Counter(i.findtext('category').strip("'") for i in r.iter('item'))
print("KLayout full-deck violations:", sum(n.values()))
for k, v in n.most_common(20): print(f"  {k}: {v}")
PY
echo "bridged GDS sha256: $(sha256sum $O/bridges/$TOP.gds | cut -d' ' -f1)"
echo "===== chain2 done: signoff $src"
exit $src
