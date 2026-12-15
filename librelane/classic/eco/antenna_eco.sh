#!/bin/bash
# check_antennas -> targets -> diode ECO + incremental reroute -> check again,
# for up to ECO_ROUNDS rounds (a reroute can push a different sink of the same
# net over the limit: job 10252, net1628).
#
#   ECO_IN_ODB=<routed odb> ECO_OUT_DIR=<writable dir> [ECO_* see antenna_eco.tcl] \
#     bash librelane/classic/eco/antenna_eco.sh
#
# Result in $ECO_OUT_DIR/final/. Exit 0: no antenna violations and no route
# DRC. 3: antenna violations remain. 4: route DRC violations.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
: "${ECO_IN_ODB:?}" "${ECO_OUT_DIR:?}"
OR="openroad -exit -no_splash -threads ${ECO_THREADS:-$(nproc)}"
rounds=${ECO_ROUNDS:-3}
out=$ECO_OUT_DIR
mkdir -p "$out"
printf 'read_db $::env(CHECK_ODB)\ncheck_antennas -verbose\n' > "$out/check.tcl"

odb=$ECO_IN_ODB
CHECK_ODB=$odb $OR "$out/check.tcl" > "$out/antenna_before.log" 2>&1
python3 "$here/parse_antenna.py" "$out/antenna_before.log" > "$out/targets_r1.tsv"

drc=0
for r in $(seq 1 "$rounds"); do
  if [ ! -s "$out/targets_r$r.tsv" ]; then break; fi
  echo "===== ECO round $r: $(wc -l < "$out/targets_r$r.tsv") pin(s) ====="
  ECO_IN_ODB=$odb ECO_TARGETS=$out/targets_r$r.tsv ECO_OUT_DIR=$out/r$r ECO_NAME_PREFIX=${ECO_NAME_BASE:-ANTENNA_ECO}_R$r \
    $OR "$here/antenna_eco.tcl" 2>&1 | tee "$out/eco_r$r.log"
  [ "${ECO_DRY_RUN:-0}" = 1 ] && exit 0
  odb=$out/r$r/$(basename "$ECO_IN_ODB")
  drc=$(grep -c "violation type" "$out/r$r"/*.drc 2>/dev/null || true)
  python3 "$here/parse_antenna.py" "$out/eco_r$r.log" > "$out/targets_r$((r + 1)).tsv"
  echo "===== round $r: route DRC ${drc:-0}, antenna pins left $(wc -l < "$out/targets_r$((r + 1)).tsv") ====="
  if [ "${drc:-0}" -gt 0 ]; then break; fi
done

ln -sfn "$(dirname "$odb")" "$out/final"
left=$(wc -l < "$(ls "$out"/targets_r*.tsv | sort -V | tail -1)")
echo "===== ECO done: route DRC ${drc:-0}, antenna pins left $left, result in $out/final ====="
[ "${drc:-0}" -gt 0 ] && exit 4
[ "$left" -gt 0 ] && exit 3
exit 0
