#!/usr/bin/env bash
#
# Run riscv-formal against Hazard3 as GrouperSoC builds it (hw/rtl/cpu_ss.sv).
#
#   hw/formal/cpu/hazard3/run.sh                    # checks, checks_etrap, checks_live
#   hw/formal/cpu/hazard3/run.sh insn_add_ch0       # named checks only
#   JOBS=8 WORK=/path hw/formal/cpu/hazard3/run.sh
#
# Uses the riscv-formal that Hazard3 vendors (ip/hazard3/test/formal/
# riscv-formal/riscv-formal), the revision its testbench was written against,
# and Hazard3's own testbench (tb/hazard3_rvfi_wrapper.v), rewritten to
# Grouper's CPU parameters by make_wrapper.py. Nothing under ip/ is modified:
# the checkout is copied to $WORK (default build/formal/hazard3-rvfi) and the
# core is staged there as cores/grouper_hazard3.
#
# Needs sby, yosys (with read_verilog -formal) and boolector on PATH
# (source ~/Documents/EDAs/env.sh) and the ip/hazard3 submodule checked out
# recursively.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../../.." && pwd)"
H3="$REPO_ROOT/ip/hazard3"
RVF_SRC="$H3/test/formal/riscv-formal/riscv-formal"
TB="$H3/test/formal/riscv-formal/tb"
WORK="${WORK:-$REPO_ROOT/build/formal/hazard3-rvfi}"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
CFGS=(checks checks_etrap checks_live)

[ -f "$RVF_SRC/checks/genchecks.py" ] || {
    echo "ERROR: $RVF_SRC missing - git submodule update --init --recursive ip/hazard3" >&2
    exit 1
}
for t in sby yosys boolector python3; do
    command -v "$t" >/dev/null || { echo "ERROR: $t not on PATH - source ~/Documents/EDAs/env.sh" >&2; exit 1; }
done

rm -rf "$WORK"
mkdir -p "$WORK"
cp -R "$RVF_SRC/." "$WORK/"
CORE="$WORK/cores/grouper_hazard3"
mkdir -p "$CORE/hdl"

# Same file staging as Hazard3's cores/hazard3/generate.sh.
export PROJ_ROOT="$H3" HDL="$H3/hdl"
# shellcheck disable=SC2046
cp $("$H3/scripts/listfiles" "$TB/hazard3_rvfi.f") "$CORE/hdl/"
for incdir in $("$H3/scripts/listfiles" -f flati "$TB/hazard3_rvfi.f"); do
    cp "$incdir"/*.vh "$CORE/hdl/"
done
python3 "$HERE/make_wrapper.py" "$TB/hazard3_rvfi_wrapper.v" "$CORE/hdl/hazard3_rvfi_wrapper.v"
cp "$HERE"/checks*.cfg "$CORE/"

cd "$CORE"
for cfg in "${CFGS[@]}"; do
    python3 ../../checks/genchecks.py "$cfg" > "genchecks_$cfg.log"
done

selected=()
for cfg in "${CFGS[@]}"; do
    if [ "$#" -gt 0 ]; then
        checks=()
        for c in "$@"; do [ -f "$cfg/$c.sby" ] && checks+=("$c"); done
    else
        read -r -a checks <<< "$(sed -n 's/^all: *//p' "$cfg/makefile")"
    fi
    [ "${#checks[@]}" -eq 0 ] && continue
    targets=()
    for c in "${checks[@]}"; do selected+=("$cfg/$c"); targets+=("$c/status"); done
    make -C "$cfg" -k -j"$JOBS" "${targets[@]}" > "make_$cfg.log" 2>&1 || true
done

pass=0; fail=0; other=0
for chk in ${selected[@]+"${selected[@]}"}; do
    s="$chk/status"
    if [ -f "$s" ]; then result="$(awk '{print $1}' "$s")"; else result=MISSING; fi
    case "$result" in
        PASS) pass=$((pass+1)) ;;
        FAIL) fail=$((fail+1)); echo "FAIL  $chk" ;;
        *)    other=$((other+1)); echo "$result  $chk" ;;
    esac
done
echo "hazard3 riscv-formal: $pass passed, $fail failed, $other other  (results: $CORE/checks*)"
[ "${#selected[@]}" -gt 0 ] || { echo "ERROR: no check selected" >&2; exit 1; }
[ "$fail" -eq 0 ] && [ "$other" -eq 0 ]
