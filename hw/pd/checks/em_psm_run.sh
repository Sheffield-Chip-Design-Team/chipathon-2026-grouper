#!/bin/bash
# Supply-entry EM with PDNSim (see em_psm_entry.tcl), then the width-aware check.
#   em_psm_run.sh OUTDIR [CASE=ram|stress] [REBUILD=0|1]
# Defaults: the ace_hz_qspi4 run's placed odb (step 36) with the PDN rebuilt from
# librelane/classic/pdn_cfg.tcl, ff 3.6 V. Override ODB/SDCF/SPEF/PDN_CFG_PROTO,
# PDN_ENTRY_STRAPS and RING_*/FINGERS_* in the environment.
#
# 125 C candidate (run c6, 18 Dec 2026): worst 0.81x (ram, ff, placed parasitics),
# 0 over 1.0x; the as-is grid with the same west stack is 2.56x.
#   PDN_ENTRY_STRAPS="VSS 21.11 9.9 VSS 45.735 9.9 VSS 59.265 9.9 VSS 71.115 9.9 VSS 83.89 9.9 VSS 101.48 9.9
#                     VDD 133.885 9.9 VDD 145.735 9.9 VDD 159.265 9.9 VDD 171.115 9.9 VDD 183.89 9.9 VDD 197.18 9.9"
#   PDN_EXTRA_VSTRAPS="VDD 67.76 5.04 VSS 157.92 5.04"
set -o pipefail
G=$(cd "$(dirname "$0")/../../.." && pwd); H=$G/hw/pd/checks
RUN=${RUN:-$G/librelane/classic/runs/ace_hz_qspi4}
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
export REPO=$G PDK_ROOT=${PDK_ROOT:-$G/../../../gf180mcu} CORNER=${CORNER:-ff_n40C_3v60} RC=${RC:-min} V=${V:-3.6} OUT \
  CASE=${2:-ram} REBUILD=${3:-1} \
  ODB=${ODB:-$RUN/36-openroad-resizertimingpostgrt/grouper_soc_chip_core.odb} \
  SDCF=${SDCF:-$RUN/36-openroad-resizertimingpostgrt/grouper_soc_chip_core.sdc} \
  PDNENV=${PDNENV:-$RUN/13-openroad-generatepdn/_env.tcl} \
  SCRIPTS_DIR=${SCRIPTS_DIR:-$($HOME/Documents/EDAs/tools/librelane-3.1-venv/bin/python3 -c 'import librelane,os;print(os.path.dirname(librelane.__file__)+"/scripts")')} \
  PDN_CFG_PROTO=${PDN_CFG_PROTO:-$G/librelane/classic/pdn_cfg.tcl}
[ -n "$PDN_ENTRY_STRAPS" ] && export PDN_ENTRY_STRAPS
[ -n "$PDN_EXTRA_VSTRAPS" ] && export PDN_EXTRA_VSTRAPS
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
python3 $H/em_psm_check.py "$OUT" ${CHECK_ARGS:-}
