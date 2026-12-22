#!/bin/bash
# The organisers' validate-info and chipathon-audit --strict on a git ref of this repo, against the project DEF,
# with a renamed-port control that must fail, and a comparison of the pin template their tool generates with ours.
#   organisers_audit.sh <chipathon2026-integration checkout> <extra_be_checks checkout> <new work dir> [ref]
# Checkouts used on 22 Dec 2026: d-m-bailey/chipathon2026-integration agent/project-padframe-makefile 2f41a0a,
# d-m-bailey/extra_be_checks wafer.space-run1 2714ef5 (the branch LVS_BRANCH names in their fullchip_lvs.py).
# Needs klayout, cmake, and a Python 3.10+ with PyYAML and requests (PY=...). Nothing here fetches anything.
set -euo pipefail
[ $# -ge 3 ] || { sed -n 2,8p "$0"; exit 2; }
G=$(cd "$(dirname "$0")" && git rev-parse --show-toplevel)
I=$(cd "$1" && pwd); L=$(cd "$2" && pwd); [ ! -e "$3" ] || { echo "$3 exists"; exit 2; }
mkdir -p "$3"; W=$(cd "$3" && pwd); REF=${4:-HEAD}; PY=${PY:-python3}
cd "$G"; . hw/pd/pdk.sh; export PDK_ROOT PDK=gf180mcuD TECH_PDK=$PDK_ROOT/gf180mcuD PYTHONPATH=$I/chipathon2026-system/src
"$PY" -c 'import sys, yaml, requests; assert sys.version_info >= (3, 10)'
T=grouper_soc_chip_core; DEF=hw/pd/integration/A12/project_defs/ACE/A12_ACE.def
mkdir -p "$W/data/A12" "$W/ctl/A12"
git archive "$REF" info.yaml librelane/classic/lvs_config.json final/gds final/pnl hw/pd/lvs hw/pd/integration \
  docs/Export_Control_GF_Rev8.2_Grouper.docx | tar -x -C "$W/data/A12"
echo "ref $(git rev-parse --short "$REF"), GDS $(shasum -a 256 "$W/data/A12/final/gds/$T.gds" | cut -c1-64)"
cp -R "$W/data/A12/." "$W/ctl/A12/"
"$PY" - "$W/ctl/A12/final/pnl/$T.pnl.v" <<'P'
import re, sys
s, n = re.subn(r"\bgpio_7_OE\b", "gpio_7_OEX", open(sys.argv[1]).read()); assert n; open(sys.argv[1], "w").write(s)
P
for d in data ctl; do printf 'Data root: %s\nA12: https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper\n  info.yaml: info.yaml\n  lvs_config: librelane/classic/lvs_config.json\n  TOP_LAYOUT: %s\n  GDS saved: final/gds/%s.gds\n' "$W/$d" $T $T > "$W/$d.report"; done
cd "$I"; mkdir -p build/tools
[ -e build/tools/extra_be_checks ] || ln -s "$L" build/tools/extra_be_checks
[ "$(cd build/tools/extra_be_checks && pwd -P)" = "$(cd "$L" && pwd -P)" ] || { echo "$I/build/tools/extra_be_checks is not $L"; exit 2; }
[ -x build/padring ] || { cmake -S . -B build && cmake --build build --target padring; } > "$W/cmake.log" 2>&1
audit(){ "$PY" -m chipathon2026_integration.gds_project_audit "$W/$1.report" --tech-pdk "$TECH_PDK" --strict --quiet-text \
  --project-def "$W/data/A12/$DEF" -o "$W/$1.csv" > "$W/$1.log" 2>&1; }
fail=0
"$PY" -m chipathon2026_integration.cli validate-info "$W/data/A12/info.yaml" || fail=1
audit data & A=$!; audit ctl & C=$!
make -f chipathon2026-system/Makefile.padframe project-def-A12/ACE DATA_ROOT="$W/data" OUTPUT_DIR="$W/out" PYTHON="$PY" \
  PDK_ROOT="$PDK_ROOT" PDK=$PDK TECH_PDK="$TECH_PDK" > "$W/projdef.log" 2>&1 & P=$!
if wait $A; then echo "PASS audit --strict"; else echo "FAIL audit --strict"; grep ERROR "$W/data.log" || tail -5 "$W/data.log"; fail=1; fi
if wait $C; then echo "FAIL control: the renamed port was accepted"; fail=1
elif grep -q 'missing DEF nets: gpio_7_OE$' "$W/ctl.log"; then echo "PASS control: the renamed port is rejected"
else echo "FAIL control: failed for another reason"; tail -5 "$W/ctl.log"; fail=1; fi
f(){ grep -vE '^#|^[[:space:]]*$' "$1"; }
if wait $P && diff <(f "$W/out/A12/project_defs/ACE/A12_ACE.def") <(f "$W/data/A12/$DEF") > "$W/def.diff"; then echo "PASS generated pin template = $DEF"
else echo "FAIL generated pin template, see $W/def.diff and projdef.log"; fail=1; fi
exit $fail
