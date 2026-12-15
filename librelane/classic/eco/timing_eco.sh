#!/bin/bash
# Timing / max-slew / max-cap ECO rounds on a routed design:
#   timing_eco.tcl (repair on a calibrated estimate + incremental reroute)
#   -> rcx_sta.tcl per corner (RCX + STA, as signoff) -> next round on the result.
#
#   ECO_IN_ODB=<routed odb> ECO_OUT_DIR=<dir> ECO_SDC=<sdc> \
#   ECO_LIBS_<corner>=... ECO_RCX_RULES_<corner>=... [ECO_* see timing_eco.tcl] \
#     bash librelane/classic/eco/timing_eco.sh
#
# Stops when max slew and max cap are clean in every corner and max_ss setup
# WNS gained < ECO_MIN_GAIN_NS (default 1) over the last round (or is >= 0);
# on route DRC; or after ECO_ROUNDS (default 3). Setup is reported, not gated.
# Result in $ECO_OUT_DIR/final. Exit 0: slew and cap clean. 3: slew or cap
# left. 4: route DRC.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
: "${ECO_IN_ODB:?}" "${ECO_OUT_DIR:?}" "${ECO_SDC:?}"
export ECO_TCL_DIR=$here
OR="openroad -exit -no_splash -threads ${ECO_THREADS:-$(nproc)}"
rounds=${ECO_ROUNDS:-3}
corners=${ECO_CORNERS:-"nom_tt_025C_3v30 min_ff_n40C_3v60 max_ss_125C_3v00"}
min_gain=${ECO_MIN_GAIN_NS:-1}
out=$ECO_OUT_DIR
mkdir -p "$out"

odb=$ECO_IN_ODB
top=$(basename "$ECO_IN_ODB" .odb)
prev_ws=${ECO_BASE_SS_WS:-}
drc=0; drv=1
for r in $(seq 1 "$rounds"); do
  echo "===== timing ECO round $r ====="
  # RSZ-0074 ("Failed to build tree from global routes ... net 'X'") is an
  # OpenROAD route-tree quirk on single nets (job 10262: an 8-pin regfile net).
  # Leave that net alone and retry, up to ECO_RSZ_RETRIES times.
  for try in $(seq 0 "${ECO_RSZ_RETRIES:-5}"); do
    rm -f "$out/r$r/$top.odb"
    ECO_IN_ODB=$odb ECO_OUT_DIR=$out/r$r $OR "$here/timing_eco.tcl" 2>&1 | tee "$out/eco_r$r.log" \
      | grep -E '^\[ECO\]|^ECOSTA|u_icg/E|RSZ-00(3[0-9]|4[0-9]|5[0-9]|7[0-9]|9[4-9])|DPL-|DRT-0199|ERROR' || true
    [ -s "$out/r$r/$top.odb" ] && break
    bad=$(grep -oE "RSZ-0074\] .* and net '[^']+'" "$out/eco_r$r.log" | head -1 | sed -E "s/.*and net '([^']+)'/\1/" || true)
    [ -n "$bad" ] || break
    echo "[ECO] RSZ-0074 on $bad: retrying with it dont_touch"
    export ECO_DONT_TOUCH_NETS="${ECO_DONT_TOUCH_NETS:-} $bad"
  done
  odb=$out/r$r/$top.odb
  [ -s "$odb" ] || { echo "round $r wrote no odb"; exit 1; }
  drc=$(grep -c "violation type" "$out/r$r/$top.drc" 2>/dev/null || true)

  : > "$out/sta_r$r.txt"
  for c in $corners; do
    ECO_IN_ODB=$odb ECO_CORNER=$c ECO_OUT_DIR=$out/r$r/sta $OR "$here/rcx_sta.tcl" \
      > "$out/r$r/rcx_sta.$c.log" 2>&1 || { echo "rcx_sta $c failed"; tail -20 "$out/r$r/rcx_sta.$c.log"; exit 1; }
    grep -E '^ECOSTA' "$out/r$r/rcx_sta.$c.log" | tee -a "$out/sta_r$r.txt"
    grep -A1 'u_icg/E' "$out/r$r/rcx_sta.$c.log" | head -1 || true
  done

  # Max cap under the clock/data policy (eco_common.tcl eco_cap_split): data
  # nets against the SDC limit, clock nets against the library's.
  drv=$(awk '{for(i=1;i<=NF;i++) if($i=="slew_viol"||$i=="cap_data"||$i=="cap_clk_lib") s+=$(i+1)} END{print s+0}' "$out/sta_r$r.txt")
  ws=$(awk '$3=="max_ss_125C_3v00"{for(i=1;i<=NF;i++) if($i=="setup_ws") print $(i+1)}' "$out/sta_r$r.txt")
  echo "===== round $r: route DRC ${drc:-0}, slew+cap (policy) violations $drv, max_ss setup WNS $ws ====="
  ln -sfn "r$r" "$out/final"
  [ "${drc:-0}" -gt 0 ] && break
  if [ "$drv" -eq 0 ]; then
    if [ -z "$prev_ws" ] || awk -v a="$ws" -v b="$prev_ws" -v g="$min_gain" 'BEGIN{exit !((a >= 0) || (a - b < g))}'; then
      break
    fi
  fi
  prev_ws=$ws
done

echo "===== timing ECO done: route DRC ${drc:-0}, slew+cap (policy) violations $drv, result in $out/final ====="
[ "${drc:-0}" -gt 0 ] && exit 4
[ "$drv" -gt 0 ] && exit 3
exit 0
