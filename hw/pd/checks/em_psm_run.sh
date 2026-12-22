#!/bin/bash
# Supply-entry EM with PDNSim (see em_psm_entry.tcl), then the width-aware check.
#   em_psm_run.sh OUTDIR [CASE=ram|stress] [REBUILD=0|1]
# Defaults: the ace_hz_qspi4 run's placed odb (step 36) with the PDN rebuilt from
# librelane/classic/pdn_cfg.tcl, ff 3.6 V. Override ODB/SDCF/SPEF/PDN_CFG_PROTO,
# PDN_ENTRY_STRAPS and RING_*/FINGERS_* in the environment.
#
# The PDN is pdn_cfg_ace_hz.tcl's (entry straps, extra straps, west stack);
# PDN_ENTRY_STRAPS / PDN_EXTRA_VSTRAPS in the environment override its lists.
# Load: ff_125C_3v60, the highest current at the temperature of the EM limits.
# Without SPEF (placed parasitics) the check scales currents by 1.25. For the
# same design (ace_hz_qspi4), routed max-RC SPEF reads x1.195 (ram, 26.02 mA)
# and x1.20 (stress, 28.81 mA) over its placed estimate (21.77 / 23.99 mA).
# final/ (ace_hz_irqspis, the larger design the next re-harden builds) reads
# 26.59 / 29.93 mA routed, x1.22 / x1.25 over qspi4's placed estimate, so
# x1.25 covers the total current with 0-2% to spare; it does not cover a
# different current distribution. After a re-harden run this script on that
# run's own odb and routed SPEF (REBUILD=0 SPEF=..., scale 1.0).
# Read em_psm_check.py's numbers, not PDNSim's own EM report: psm leaves
# 9 um gaps in the VDD Metal4/Metal5 column every 180 um that the metal does
# not have, and the raw report reads ~1.35x there (patch() bridges them).
#
# The supply fingers are the DVSS/DVDD pad cells' Metal2 pins (padring W07 and
# W08), so the check models those pads' own metal (pad_net_export.py from the
# PDK GDS) instead of six ideal sources; PADS="" turns that off.
set -o pipefail
G=$(cd "$(dirname "$0")/../../.." && pwd); H=$G/hw/pd/checks
RUN=${RUN:-$G/librelane/classic/runs/ace_hz_qspi4}
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
REPO=$G; . "$G/hw/pd/pdk.sh" || exit 1   # open_pdks gf180mcuD 354ca965
export REPO=$G PDK_ROOT CORNER=${CORNER:-ff_125C_3v60} RC=${RC:-min} V=${V:-3.6} OUT \
  CASE=${2:-ram} REBUILD=${3:-1} \
  ODB=${ODB:-$RUN/36-openroad-resizertimingpostgrt/grouper_soc_chip_core.odb} \
  SDCF=${SDCF:-$RUN/36-openroad-resizertimingpostgrt/grouper_soc_chip_core.sdc} \
  PDNENV=${PDNENV:-$RUN/13-openroad-generatepdn/_env.tcl} \
  SCRIPTS_DIR=${SCRIPTS_DIR:-$($HOME/Documents/EDAs/tools/librelane-3.1-venv/bin/python3 -c 'import librelane,os;print(os.path.dirname(librelane.__file__)+"/scripts")')} \
  PDN_CFG_PROTO=${PDN_CFG_PROTO:-$G/librelane/classic/pdn_cfg_ace_hz.tcl}
[ -n "${PDN_ENTRY_STRAPS+x}" ] && export PDN_ENTRY_STRAPS
[ -n "${PDN_EXTRA_VSTRAPS+x}" ] && export PDN_EXTRA_VSTRAPS
[ -n "${ACE_WEST_INNER+x}" ] && export ACE_WEST_INNER
[ -n "${ACE_WEST_M5+x}" ] && export ACE_WEST_M5
[ -n "${ACE_WEST_BALLAST+x}" ] && export ACE_WEST_BALLAST
[ -n "${ACE_WEST_Y1_VSS+x}" ] && export ACE_WEST_Y1_VSS
[ -n "${ACE_WEST_Y1_VDD+x}" ] && export ACE_WEST_Y1_VDD
export WEST=${WEST:-1} PRUNE=${PRUNE:-1} SRAM_ONE_EDGE=${SRAM_ONE_EDGE:-1} \
  TEMPLATE_DEF=${TEMPLATE_DEF:-$G/hw/pd/integration/A12/project_defs/ACE/A12_ACE.def}
# West ring (Metal4) and the template's Metal2 supply fingers, um.
export RING=${RING:-"VSS ${RING_VSS_X1:-1.12} ${RING_VSS_X2:-6.12} VDD ${RING_VDD_X1:-8.12} ${RING_VDD_X2:-13.12}"}
export RING_VSS_X1=${RING_VSS_X1:-1.12} RING_VSS_X2=${RING_VSS_X2:-6.12} RING_VDD_X1=${RING_VDD_X1:-8.12} RING_VDD_X2=${RING_VDD_X2:-13.12}
export FINGERS_VSS=${FINGERS_VSS:-"16.36 25.86 28.76 39.01 40.61 50.86 54.14 64.39 65.99 76.24 79.14 88.64"}
export FINGERS_VDD=${FINGERS_VDD:-"116.36 125.86 128.76 139.01 140.61 150.86 154.14 164.39 165.99 176.24 179.14 188.64"}
cd "$OUT" && openroad -no_init -exit $H/em_psm_entry.tcl > log 2>&1; rc=$?
grep -E 'POWER |REBUILD|PRUNE|ace_pdn_west|check_power_grid|Total power|Worstcase IR|Maximum current|ERROR' log
[ $rc -eq 0 ] || { echo "openroad rc=$rc"; exit $rc; }
[ -z "${SPEF:-}" ] && SCALE_ARG="--scale ${SCALE:-1.25}" || SCALE_ARG="--scale ${SCALE:-1.0}"
PAD_ARGS=""
IOGDS=${IOGDS:-$PDK_ROOT/gf180mcuD/libs.ref/gf180mcu_fd_io/gds/gf180mcu_fd_io.gds}
for np_ in ${PADS-VSS=gf180mcu_fd_io__dvss VDD=gf180mcu_fd_io__dvdd}; do
  n_=${np_%%=*}; c_=${np_#*=}
  klayout -b -r $H/pad_net_export.py -rd gds=$IOGDS -rd cell=$c_ -rd out=$OUT/pad_$n_.csv > $OUT/pad_$n_.log 2>&1 \
    || { cat $OUT/pad_$n_.log; exit 1; }
  PAD_ARGS="$PAD_ARGS --pad $n_=$OUT/pad_$n_.csv"
done
python3 $H/em_psm_check.py "$OUT" $SCALE_ARG $PAD_ARGS ${CHECK_ARGS:-}
