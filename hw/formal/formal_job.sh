#!/bin/bash
# formal_job.sh - SGE job: run SymbiYosys tasks from hw/formal in parallel and
# print a pass/fail table.
#
#   TASKS="cpu/cpu_ss.sby:full soc/periph_ss.sby:soc" JOBS=8 \
#     hqsub --snapshot --project <p> --cpus 8 hw/formal/formal_job.sh
#
# TASKS    <sby>:<task> pairs relative to hw/formal (default: every task in the
#          Makefile's FORMAL_TASKS and FORMAL_KNOWN_FAIL)
# JOBS     tasks at a time (default 8)
# TIMEOUT  seconds per task (default 14400)
# SRC      repo snapshot (read-only NFS; copied to /foss/runs)
#
# Each task's log is streamed into stdout when it finishes. Counterexample
# VCDs stay under /foss/runs/fv-<JOB_ID>/. Exits non-zero if any task fails.
set -uo pipefail
export PATH=/foss/tools/bin:$PATH
SRC=${SRC:-/foss/designs/grouper}
W=/foss/runs/fv-${JOB_ID:-manual}; rm -rf "$W"; mkdir -p "$W"
cp -a "$SRC/hw" "$SRC/ip" "$SRC/Makefile" "$W/" || exit 1
cd "$W/hw/formal" || exit 1
command -v bitwuzla >/dev/null || sed -i 's/smtbmc bitwuzla/smtbmc yices/' */*.sby

if [ -z "${TASKS:-}" ]; then
  TASKS=$(make -s -f "$W/Makefile" -pn 2>/dev/null |
          sed -n -E 's/^FORMAL_(TASKS|KNOWN_FAIL) *:?= *//p' | tr '\n' ' ')
fi
echo "===== tasks: $TASKS"

run_task() {
  local t=$1 sby=${1%%:*} task=${1##*:}
  local d; d=$(dirname "$sby")
  local start=$SECONDS
  ( cd "$d" && timeout "${TIMEOUT:-14400}" sby -f "$(basename "$sby")" "$task" \
      > "sby_${task}.out" 2>&1 )
  local rc=$?
  {
    echo "===== $t rc=$rc $((SECONDS - start))s"
    grep -hE 'DONE|failed assertion|Assert failed|reached cover|unreached cover|ERROR' \
      "$d/sby_${task}.out" | tail -40
  } > "$W/result_${t//[\/:]/_}.txt"
  cat "$W/result_${t//[\/:]/_}.txt"
  echo "$t $rc" >> "$W/summary.txt"
}
export -f run_task; export W TIMEOUT

printf '%s\n' $TASKS | xargs -P "${JOBS:-8}" -I{} bash -c 'run_task "$@"' _ {}

echo "===== summary"
fail=0
while read -r t rc; do
  [ "$rc" -eq 0 ] && r=PASS || { r=FAIL; fail=1; }
  [ "$rc" -eq 124 ] && r=TIMEOUT
  printf '%-40s %s\n' "$t" "$r"
done < <(sort "$W/summary.txt")
exit $fail
