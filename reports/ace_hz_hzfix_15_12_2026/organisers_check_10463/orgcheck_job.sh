#!/bin/bash
# Run the organisers' chipathon2026-integration tools (agent/project-padframe-makefile @ 5f41f66) on origin/main (A12)
set -uo pipefail
export PATH=$PATH:/foss/tools/bin; export PDK_ROOT=/foss/pdks PDK=gf180mcuD TECH_PDK=/foss/pdks/gf180mcuD
W=/foss/runs/orgcheck; rm -rf $W; mkdir -p $W; cp -a /foss/designs/integ $W/integ; cp -a /foss/designs/data $W/data
cd $W/integ
python3 -c "import yaml; print('pyyaml ok')"
echo "===== build padring"; cmake -S . -B build > $W/cmake.log 2>&1 && cmake --build build --target padring -j4 >> $W/cmake.log 2>&1; echo "padring build exit $?"; ls -la build/padring 2>&1 | tail -1
echo "===== project-def-A12/ACE"
make -f chipathon2026-system/Makefile.padframe project-def-A12/ACE DATA_ROOT=$W/data OUTPUT_DIR=$W/out PYTHON=python3 PDK_ROOT=/foss/pdks PDK=gf180mcuD TECH_PDK=/foss/pdks/gf180mcuD > $W/projdef.log 2>&1; echo "project-def exit $?"; tail -25 $W/projdef.log
ls -R $W/out | head -30
echo "===== compare generated DEF with ours"
G=$(ls $W/out/A12/project_defs/*ACE*.def 2>/dev/null | head -1); echo "generated: $G"
[ -n "$G" ] && { diff <(grep -vE '^#|^\s*$' "$G") <(grep -vE '^#|^\s*$' $W/data/A12/hw/pd/integration/A12/project_defs/ACE/A12_ACE_hz_placeholder.def) > $W/def.diff; echo "def diff lines: $(wc -l < $W/def.diff)"; head -20 $W/def.diff; }
cat $W/out/A12/A12_project_size.json 2>/dev/null | head -30
echo "===== chipathon-audit"
printf 'Data root: %s\nA12: https://github.com/Sheffield-Chip-Design-Team/chipathon-2026-grouper\n  info.yaml: info.yaml\n  lvs_config: librelane/classic/lvs_config.json\n  TOP_LAYOUT: grouper_soc_chip_core\n  GDS saved: final/gds/grouper_soc_chip_core.gds\n' $W/data > $W/download.report
PYTHONPATH=chipathon2026-system/src python3 -m chipathon2026_integration.gds_project_audit $W/download.report -o $W/audit.csv --strict; echo "audit exit $?"
cat $W/audit.csv
echo "===== validate-info"; PYTHONPATH=chipathon2026-system/src python3 -m chipathon2026_integration.cli validate-info $W/data/A12/info.yaml; echo "validate exit $?"
: 
PYTHONPATH=chipathon2026-system/src python3 -m chipathon2026_integration.cli --help 2>&1 | head -30
