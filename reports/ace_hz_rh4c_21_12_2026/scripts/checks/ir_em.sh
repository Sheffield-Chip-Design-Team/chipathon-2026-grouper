#!/bin/bash
# Static IR (tech-LEF sheet resistance) and EM for every SRAM case on ace_hz_rh4c.
# Same model as signoff7 (build/em_banks.sh, em_s7_*): PRUNE=0, routed min SPEF, twelve fingers,
# macro + pin1 rewrite, scale 1.0; plus the edge-loaded SRAM cases (MACRO_REGION).
# Reads the sign-off run itself (its state and config), not just final/. Outputs: build/em_rh4c_*.
source "$(dirname "$0")/common.sh"; cd $G
TAG=ace_hz_rh4c; P=rh4c; W=$(dirname $(dirname $SIGN)); RUN=$SIGN; F=$RUN/final
[ -s $F/odb/grouper_soc_chip_core.odb ] || { echo "no $F"; exit 1; }
LL=$EDAS/bin/librelane-3.1
echo "===== static IR, LAYERS_RC null"
ST=$(ls $RUN/*-openroad-stapostpnr/state_out.json | head -1)
( cd $W; { cat config_ace_hz_rh4.yaml; printf '\n# IR-drop measurement only: keep the tech-LEF sheet resistance in PSM\nLAYERS_RC: null\n'; } > config_ace_hz_rh4_irtech.yaml
  for c in nom_tt_025C_3v30 min_ff_n40C_3v60 max_ss_125C_3v00; do
    $LL config_ace_hz_rh4_irtech.yaml --pdk gf180mcuD --pdk-root $PDK_ROOT --manual-pdk --scl gf180mcu_fd_sc_mcu7t5v0 \
      --with-initial-state $ST --only OpenROAD.IRDropReport -c DEFAULT_CORNER=$c --run-tag ${P}_irt_$c --overwrite > $G/build/${P}_irt_$c.log 2>&1
    echo "$c exit $?"; grep -hE 'Net |Total power|Worstcase IR|Average IR|Percentage' runs/${P}_irt_$c/*irdropreport/irdrop.rpt
  done )
echo "===== EM"
export ODB=$F/odb/grouper_soc_chip_core.odb SDCF=$F/sdc/grouper_soc_chip_core.sdc SPEF=$F/spef/min/grouper_soc_chip_core.min.spef
post(){ S=$1; T=$2; tag=$3; mkdir -p $T; cp $S/{shapes.csv,em_VDD.rpt,em_VSS.rpt,pad_VDD.csv,pad_VSS.csv,insts.csv} $T/
  for n in VDD VSS; do python3 hw/pd/checks/em_sp_macro.py $S/$n.sp $T/${n}.m.sp > $T/macro_$n.log 2>&1
    python3 hw/pd/checks/em_sp_pin1.py $T/${n}.m.sp $T/$n.sp > $T/pin1_$n.log 2>&1; rm -f $T/${n}.m.sp; done
  python3 hw/pd/checks/em_psm_check.py $T --scale 1.0 --pad VSS=$T/pad_VSS.csv --pad VDD=$T/pad_VDD.csv --top 3 > $T.check 2>&1
  echo "$tag: check rc=$? $(grep -E 'over 1.00x' $T.check | head -1)"; grep -A3 '^top' $T.check | sed -n 2,4p | sed "s/^/$tag:/"; }
one(){ tag=$1 case=$2; shift 2; S=build/em_${P}_$tag
  env "$@" PRUNE=0 bash hw/pd/checks/em_psm_run.sh $S $case 0 > $S.log 2>&1 ; echo "$tag: em_psm_run rc=$? (nonzero when the raw star model reads over 1.0x)"
  grep -E 'POWER|SRAM activity|Worstcase IR' $S/log | sed "s/^/$tag: /"
  post $S ${S}_ns $tag; }
one b0_ram ram SRAM_BANK=0
one b0_stress stress SRAM_BANK=0
one b1_ram ram SRAM_BANK=1
one b1_stress stress SRAM_BANK=1
one alt_stress stress SRAM_BANK=alt
one b1_stress_w100 stress SRAM_BANK=1 SRAM_WRITE=1
for r in left right low high; do MACRO_REGION=$r post build/em_${P}_b0_stress build/em_${P}_b0_stress_ns$r stress_$r; done
for r in left right low high; do MACRO_REGION=$r post build/em_${P}_b1_stress build/em_${P}_b1_stress_ns$r b1stress_$r; done
echo "===== done"
