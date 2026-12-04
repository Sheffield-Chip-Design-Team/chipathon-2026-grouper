#!/usr/bin/env bash
#
# Run riscv-formal (YosysHQ) against GrouperSoC's picorv32.
#
#   hw/formal/cpu/riscv-formal/run.sh                # main + interrupt configs
#   hw/formal/cpu/riscv-formal/run.sh insn_add_ch0   # named checks only
#   ARITH=1 hw/formal/cpu/riscv-formal/run.sh        # also real MUL*/DIV/REM
#   JOBS=8 hw/formal/cpu/riscv-formal/run.sh
#
# By default this runs checks.cfg and checks_irq.cfg (about 155 checks, under
# an hour at -j3). ARITH=1 adds checks_mul.cfg and checks_div.cfg, after
# those: real 32-bit multiply/divide, which the SMT solvers may take hours to
# days to finish, or never (see hw/formal/README.md).
#
# Needs sby, yosys and boolector (and bitwuzla with ARITH=1) on PATH (source
# ~/Documents/EDAs/env.sh) and a riscv-formal checkout at $RISCV_FORMAL
# (default ~/Documents/EDAs/tools/riscv-formal), at RISCV_FORMAL_REV below.
#
# genchecks.py takes its paths from its working directory, so the core is
# staged as $RISCV_FORMAL/cores/$RISCV_FORMAL_CORE (default grouper_picorv32)
# - generated, not edited: the configs and wrapper.sv from here, picorv32.v
# from ip/picorv32. The folder is deleted and recreated, so give a run its own
# RISCV_FORMAL_CORE while another is still using the default. Results stay
# there under <config>/<check>/; a summary is printed at the end.

set -euo pipefail

RISCV_FORMAL="${RISCV_FORMAL:-$HOME/Documents/EDAs/tools/riscv-formal}"
RISCV_FORMAL_REV=c992aa6
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../../.." && pwd)"
RISCV_FORMAL_CORE="${RISCV_FORMAL_CORE:-grouper_picorv32}"
case "$RISCV_FORMAL_CORE" in
    ""|*/*|.|..) echo "ERROR: RISCV_FORMAL_CORE must be a plain folder name" >&2; exit 1 ;;
esac
CORE="$RISCV_FORMAL/cores/$RISCV_FORMAL_CORE"

# Configurations - see the header of each. The real-arithmetic ones go last.
CFGS=(checks checks_irq)
SOLVERS=(boolector)
if [ "${ARITH:-0}" = 1 ]; then
    CFGS+=(checks_mul checks_div)
    SOLVERS+=(bitwuzla)
fi

[ -f "$RISCV_FORMAL/checks/genchecks.py" ] || {
    echo "ERROR: no riscv-formal checkout at $RISCV_FORMAL" >&2
    echo "  git clone https://github.com/YosysHQ/riscv-formal.git \"$RISCV_FORMAL\"" >&2
    echo "  git -C \"$RISCV_FORMAL\" checkout $RISCV_FORMAL_REV" >&2
    exit 1
}
have_rev="$(git -C "$RISCV_FORMAL" rev-parse --short=7 HEAD)"
[ "$have_rev" = "$RISCV_FORMAL_REV" ] ||
    echo "WARNING: riscv-formal is at $have_rev, these checks were set up against $RISCV_FORMAL_REV" >&2

for t in sby yosys "${SOLVERS[@]}"; do
    command -v "$t" >/dev/null || { echo "ERROR: $t not on PATH - source ~/Documents/EDAs/env.sh" >&2; exit 1; }
done

rm -rf "$CORE"
mkdir -p "$CORE"
cp "$HERE"/checks*.cfg "$HERE/wrapper.sv" "$CORE/"
cp -R "$HERE/insns" "$CORE/insns"
cp "$REPO_ROOT/ip/picorv32/picorv32.v" "$CORE/picorv32.v"

cd "$CORE"
for cfg in "${CFGS[@]}"; do
    python3 ../../checks/genchecks.py "$cfg" > "genchecks_$cfg.log"
    # Use the fixed DIV/REM spec models in ./insns (see the header of each).
    sed -i.bak -E 's#/\.\./\.\./insns/insn_(div|rem)\.v$#/insns/insn_\1.v#' "${cfg:?}"/*.sby
    rm -f "${cfg:?}"/*.sby.bak
done

# Every check selected, per config, so one that left no status behind (sby
# died, make stopped early) is reported rather than silently skipped.
selected=()
for cfg in "${CFGS[@]}"; do
    if [ "$#" -gt 0 ]; then
        checks=()
        for c in "$@"; do [ -f "$cfg/$c.sby" ] && checks+=("$c"); done
    else
        read -r -a checks <<< "$(sed -n 's/^all: *//p' "$cfg/makefile")"
    fi
    [ "${#checks[@]}" -eq 0 ] && continue
    for c in "${checks[@]}"; do selected+=("$cfg/$c"); done
    targets=()
    for c in "${checks[@]}"; do targets+=("$c/status"); done
    make -C "$cfg" -k -j"$JOBS" "${targets[@]}" > "make_$cfg.log" 2>&1 || true
done

# Summary: one line per check that did not pass.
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
echo "riscv-formal: $pass passed, $fail failed, $other other  (results: $CORE/checks*)"
[ "${#selected[@]}" -gt 0 ] || { echo "ERROR: no check selected" >&2; exit 1; }
[ "$fail" -eq 0 ] && [ "$other" -eq 0 ]
