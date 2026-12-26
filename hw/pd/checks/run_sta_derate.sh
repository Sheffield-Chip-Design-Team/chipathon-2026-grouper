#!/bin/bash
# Derate sweep on final/: every corner at 0 (= sign-off 5%), 3, 5, 7 and 10%.
# Usage: hw/pd/checks/run_sta_derate.sh [repo] [workdir]   (needs openroad, PDK_ROOT)
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
R=$(cd "${1:-$D/../../..}" && pwd)
W=${2:-$R/build/sta_derate}; mkdir -p "$W"; cd "$W"
export REPO=$R; . "$R/hw/pd/pdk.sh" || exit 1   # open_pdks gf180mcuD 354ca965
for x in "ss_125C_3v00 max" "ff_n40C_3v60 min" "tt_025C_3v30 nom"; do
  set -- $x
  for d in 0 0.03 0.05 0.07 0.10; do
    CORNER=$1 RC=$2 DERATE=$d openroad -no_init -exit "$D/sta_derate.tcl" > log_$1_$d.txt 2>&1 &
  done
  wait
done
grep -h '^DERATE' log_*.txt | sort
