#!/bin/bash
# Supply-entry EM with PDNSim (see em_psm_entry.tcl), then the width-aware check.
#   em_psm_run.sh OUTDIR [CASE=ram|stress] [REBUILD=0|1]
# Defaults: the ace_hz_qspi4 run's placed odb (step 36) with the PDN rebuilt from
# librelane/classic/pdn_cfg.tcl, ff 3.6 V. Override ODB/SDCF/SPEF/PDN_CFG_PROTO,
# PDN_ENTRY_STRAPS and RING_*/FINGERS_* in the environment.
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
# West ring (Metal4) and the template's Metal2 supply fingers, um.
export RING_VSS_X1=${RING_VSS_X1:-1.12} RING_VSS_X2=${RING_VSS_X2:-6.12} RING_VDD_X1=${RING_VDD_X1:-8.12} RING_VDD_X2=${RING_VDD_X2:-13.12}
export FINGERS_VSS=${FINGERS_VSS:-"16.36 25.86 28.76 39.01 40.61 50.86 54.14 64.39 65.99 76.24 79.14 88.64"}
export FINGERS_VDD=${FINGERS_VDD:-"116.36 125.86 128.76 139.01 140.61 150.86 154.14 164.39 165.99 176.24 179.14 188.64"}
cd "$OUT" && openroad -no_init -exit $H/em_psm_entry.tcl > log 2>&1; rc=$?
grep -E 'check_power_grid|Total power|Worstcase IR|Maximum current|ERROR' log
[ $rc -eq 0 ] || { echo "openroad rc=$rc"; exit $rc; }
python3 $H/em_psm_check.py "$OUT"
