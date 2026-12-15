#!/bin/bash
# run_matrix_job.sh - SGE job: run CI legs from .github/sim-ci-targets.yaml in
# parallel, each in its own copy of the tree, and print a pass/fail table.
#
#   LEGS="sw_gpio_regs ahb_spi_m_directed" JOBS=6 hqsub ... hw/tb/run_matrix_job.sh
#
# LEGS  leg names to run (default: every leg in the YAML). Extra legs that are
#       not in the YAML: sw_reset_inflight (default target, FW_TEST=reset_inflight,
#       with WAVE_WINDOW=1 so the cycles around each bank switch are logged).
# ALSO  legs to run on top of LEGS or the default set
# JOBS  legs at a time (default 6)
# SRC   repo snapshot to test (read-only NFS; copied to /foss/runs)
#
# Each leg's log is streamed into this job's stdout when it finishes, between
# "===== leg <name> =====" markers, so hqlog -f shows progress. Exits non-zero
# if any leg that is not fail_ok failed.
set -uo pipefail
SRC=${SRC:-/foss/designs/grouper}
W=/foss/runs/matrix-${JOB_ID:-manual}; rm -rf "$W"; mkdir -p "$W"
cp -a "$SRC" "$W/base" || exit 1
cd "$W/base" || exit 1
export PATH=$PATH:/foss/tools/riscv-gnu-toolchain/bin

# Private venv seeded from the shared one; rewrite console-script shebangs.
unset PYTHONPATH
python3 -m venv "$W/.env" && source "$W/.env/bin/activate" || exit 1
cp -a /foss/designs/prevenv/lib/python3.12/site-packages/. "$W/.env/lib/python3.12/site-packages/"
for f in /foss/designs/prevenv/bin/*; do
  n=$W/.env/bin/$(basename "$f"); [ -e "$n" ] && continue
  sed "1s|^#!.*/bin/python.*|#!$W/.env/bin/python|" "$f" > "$n" && chmod +x "$n"
done
find . -name '*.core' -exec sed -i 's/\r$//' {} +

# One line per leg: name|core|target|kind|fw_test|fail_ok|group|coverage|fusesoc_args|pattern|extra env
python3 - > "$W/legs.txt" <<'EOF'
import os, yaml
cfg = yaml.safe_load(open(".github/sim-ci-targets.yaml"))
legs = cfg["targets"] if isinstance(cfg, dict) else cfg
rows = {}
for t in legs:
    rows[t["name"]] = "|".join([t["name"], t["core"], t["fusesoc_target"], t["kind"],
                               str(t.get("fw_test") or ""), str(t.get("fail_ok", False)).lower(),
                               t.get("group", "directed_tb"), t.get("coverage_scope", "full"),
                               t.get("fusesoc_args", ""), t.get("success_pattern", ""), ""])
rows["sw_reset_inflight"] = "|".join(["sw_reset_inflight", "sharc:soc_ip:grouper_soc_directed",
                                      "default", "cocotb", "reset_inflight", "false",
                                      "directed_tb", "full", "--no-export", "", "WAVE_WINDOW=1"])
want = os.environ.get("LEGS", "").split() or [n for n in rows if n != "sw_reset_inflight"]
want += [n for n in os.environ.get("ALSO", "").split() if n not in want]
for n in want:
    if n not in rows:
        raise SystemExit(f"unknown leg {n}")
    print(rows[n])
EOF
[ -s "$W/legs.txt" ] || { echo "FATAL: no legs"; exit 1; }
echo "===== $(wc -l < "$W/legs.txt") legs, ${JOBS:-6} at a time ====="

run_leg() {
  IFS='|' read -r name core target kind fw fail_ok group cov args pattern extra <<< "$1"
  local d=$W/legs/$name
  mkdir -p "$d" && cp -a "$W/base/." "$d/tree/" && cd "$d/tree" || return 1
  fusesoc library add grouper_soc . >/dev/null 2>&1
  local rc
  env PYTHONPATH="$PWD" FW_TEST="$fw" $extra \
    python3 .github/scripts/ci/run_target.py --name "$name" --core "$core" \
      --fusesoc-target "$target" --kind "$kind" --fail-ok "$fail_ok" \
      --group "$group" --coverage-scope "$cov" --fusesoc-args="$args" \
      ${pattern:+--success-pattern "$pattern"} --out-dir "$d/out" > "$d/runner.log" 2>&1
  rc=$?
  echo "$name|$rc|$fail_ok" > "$d/result"
  {
    echo "===== leg $name (rc=$rc, fail_ok=$fail_ok) ====="
    grep -ah 'WAVE_WINDOW_JSON' "$d"/out/*.log 2>/dev/null
    grep -ahE 'TEST_RESULT|TESTS=|FAIL|Error|error:|Assert|assert|PASS' "$d"/out/*.log 2>/dev/null \
      | grep -v WAVE_WINDOW_JSON | head -150
    tail -15 "$d/runner.log"
  } > "$d/summary"
  flock "$W/out.lock" cat "$d/summary"
}
export -f run_leg
export W

xargs -a "$W/legs.txt" -d '\n' -P "${JOBS:-6}" -I{} bash -c 'run_leg "$@"' _ {}

echo "===== results ====="
fail=0
for r in "$W"/legs/*/result; do
  IFS='|' read -r name rc fail_ok < "$r"
  status=PASS; [ "$rc" = 0 ] || status=FAIL
  [ "$status" = FAIL ] && [ "$fail_ok" != true ] && fail=1
  printf '%-28s %s%s\n' "$name" "$status" "$([ "$fail_ok" = true ] && echo ' (fail_ok)')"
done
exit $fail
