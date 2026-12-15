#!/bin/bash
# ti-hzfix ECO chain on base PnR 10423 (max_ss -6.68 ns, 1 diode short, 4 route-DRC shorts),
# following reports/ace_hz_int_15_12_2026/NOTES.md steps 2, 3 and 5:
#   rip (stripe-edge diodes + route-DRC nets) -> one timing ECO round (ECO_SETUP_MARGIN=$M)
#   -> antenna ECO -> RCX STA, 3 corners.
# Env: M (setup margin, ns), TAG (run name). Results under /foss/runs/hzeco-$TAG.
set -o pipefail
export PATH=$PATH:/foss/tools/bin
G=/foss/designs/grouper; E=$G/librelane/classic/eco; I=/foss/designs/in10423
O=/foss/runs/hzeco-$TAG; mkdir -p $O
PDK=/foss/pdks/gf180mcuD
SC=$PDK/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0
IO=$PDK/libs.ref/gf180mcu_fd_io/lib/gf180mcu_fd_io
SRAM=$G/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
RULES=$PDK/libs.tech/librelane/rules.openrcx.gf180mcuD
export ECO_TCL_DIR=$E ECO_THREADS=${ECO_THREADS:-6} ECO_SDC=$I/grouper_soc_chip_core.sdc
export ECO_LIBS_nom_tt_025C_3v30="${SC}__tt_025C_3v30.lib ${IO}__tt_025C_3v30.lib.gz ${SRAM}__tt_025C_3v30.lib"
export ECO_LIBS_min_ff_n40C_3v60="${SC}__ff_n40C_3v60.lib ${IO}__ff_n40C_3v63.lib.gz ${SRAM}__ff_n40C_3v60.lib"
export ECO_LIBS_max_ss_125C_3v00="${SC}__ss_125C_3v00.lib ${IO}__ss_125C_2v97.lib.gz ${SRAM}__ss_125C_3v00.lib"
export ECO_RCX_RULES_nom_tt_025C_3v30=$RULES.nom ECO_RCX_RULES_min_ff_n40C_3v60=$RULES.min ECO_RCX_RULES_max_ss_125C_3v00=$RULES.max
OR="openroad -exit -no_splash -threads $ECO_THREADS"

echo "===== 1. rip"
RIP_IN=$I/grouper_soc_chip_core.odb RIP_OUT=$O/rip RIP_DRC=$I/grouper_soc_chip_core.drc \
  $OR /foss/designs/rip.tcl > $O/rip.log 2>&1 || { tail -30 $O/rip.log; exit 1; }
grep -E '^(nets from|removed|rip |nets without|FATAL)' $O/rip.log
echo "rip route DRC: $(grep -c 'violation type' $O/rip/drc.rpt)"

echo "===== 2. timing ECO, margin $M"
export ECO_KEEPOUT_X_UM="" ECO_KC_max_ss_125C_3v00=${ECO_KC_SS:-3.0} ECO_KC_nom_tt_025C_3v30=2.38 ECO_KC_min_ff_n40C_3v60=2.09
ECO_IN_ODB=$O/rip/grouper_soc_chip_core.odb ECO_OUT_DIR=$O/teco ECO_ROUNDS=1 ECO_SETUP_MARGIN=$M \
  ECO_BASE_SS_WS=-6.683 bash $E/timing_eco.sh; trc=$?
echo "timing ECO exit $trc"
T=$(ls -d $O/teco/r1 2>/dev/null); [ -s $T/grouper_soc_chip_core.odb ] || { echo "no timing ECO odb"; exit 1; }
cat $O/teco/sta_r1.txt
echo "timing-ECO route DRC: $(grep -c 'violation type' $T/grouper_soc_chip_core.drc 2>/dev/null)"

echo "===== 3. antenna ECO"
ECO_IN_ODB=$T/grouper_soc_chip_core.odb ECO_OUT_DIR=$O/ant ECO_NAME_BASE=ANTENNA_ECO2 bash $E/antenna_eco.sh; arc=$?
echo "antenna ECO exit $arc"
F=$(readlink -f $O/ant/final)
[ -s $F/grouper_soc_chip_core.odb ] || { echo "no antenna ECO odb"; exit 1; }

echo "===== 4. RCX STA on the result"
for c in max_ss_125C_3v00 nom_tt_025C_3v30 min_ff_n40C_3v60; do
  ECO_IN_ODB=$F/grouper_soc_chip_core.odb ECO_CORNER=$c ECO_OUT_DIR=$O/ant/sta \
    $OR $E/rcx_sta.tcl > $O/ant/rcx_sta.$c.log 2>&1 || { echo "rcx_sta $c failed"; tail -20 $O/ant/rcx_sta.$c.log; }
  grep -E '^ECOSTA' $O/ant/rcx_sta.$c.log
done
ls $F
echo "===== chain done: timing $trc antenna $arc"
