#!/bin/bash
set -uo pipefail
: "${CTS_PROFILE:?}"
export PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0 OMP_NUM_THREADS=7
tar -xzf /foss/designs/source.tgz -C /foss/runs || exit 1
cp -a /foss/designs/seed/. /foss/runs/grouper/ || exit 1
cd /foss/runs/grouper/librelane/classic || exit 1
CFG=config_cts_trial_$CTS_PROFILE.yaml
python3 scripts/make_cts_trial.py "$CTS_PROFILE" --base config_ace_hz.yaml --output "$CFG" || exit 1
cp "$CFG" /foss/runs/effective_config.yaml
PKG=$(python3 -c 'import librelane,os;print(os.path.dirname(librelane.__file__))') || exit 1
mkdir -p /foss/runs/pylib
cp -a "$PKG" /foss/runs/pylib/ || exit 1
python3 scripts/patch_cts_icg.py /foss/runs/pylib/librelane/scripts/openroad/cts.tcl --no-dummy-loads || exit 1
python3 scripts/patch_diode_pdn_guard.py /foss/runs/pylib/librelane/scripts/openroad || exit 1
export PYTHONPATH=/foss/runs/pylib:${PYTHONPATH:-}
ARGS=(--pdk "$PDK" --pdk-root "$PDK_ROOT" --manual-pdk --scl "$STD_CELL_LIBRARY" --jobs 7)
SEED=/foss/runs/grouper/$(cat /foss/designs/seed_path.txt)
TAG=main_cts_$CTS_PROFILE
echo "MAIN_CTS_START $CTS_PROFILE $(date --iso-8601=seconds)"
timeout --signal=TERM --kill-after=30s 180m librelane "$CFG" "${ARGS[@]}" --with-initial-state "$SEED" --from OpenROAD.CTS --run-tag "$TAG" --overwrite > /foss/runs/pnr.log 2>&1
RAW_RC=$?
echo "$RAW_RC" > /foss/runs/pnr.exit
echo "MAIN_CTS_RAW_RESULT $RAW_RC $(date --iso-8601=seconds)"
if [ "$RAW_RC" -eq 0 ]; then
    mkdir -p "runs/$TAG/bridges"
    klayout -b -r scripts/build_ace_pdn_bridges.py -rd "macro_gds=runs/$TAG/final/gds/grouper_soc_chip_core.gds" -rd template_def=/foss/runs/grouper/hw/pd/integration/A12/project_defs/ACE/A12_ACE.def -rd "output_gds=runs/$TAG/bridges/grouper_soc_chip_core.gds" > /foss/runs/bridges.log 2>&1
    echo "$?" > /foss/runs/bridges.exit
fi
# Recheck the user's slower SS operating point without changing the raw flow result.
RCX=$(find "runs/$TAG" -maxdepth 2 -path '*-openroad-rcx/state_out.json' -print -quit)
if [ -n "$RCX" ]; then
    python3 - "$CFG" <<'PY'
from pathlib import Path
import re,sys
s=Path(sys.argv[1]).read_text();assert len(re.findall(r'^CLOCK_PERIOD:.*$',s,re.M))==1
Path('config_cts_trial_ss8.yaml').write_text(re.sub(r'^CLOCK_PERIOD:.*$','CLOCK_PERIOD: 125',s,flags=re.M))
PY
    timeout --signal=TERM --kill-after=10s 10m librelane config_cts_trial_ss8.yaml "${ARGS[@]}" --with-initial-state "$RCX" --from OpenROAD.STAPostPNR --to OpenROAD.STAPostPNR --run-tag "${TAG}_ss8" --overwrite > /foss/runs/ss8.log 2>&1
    echo "$?" > /foss/runs/ss8.exit
fi
python3 /foss/designs/collect_trial.py
exit 0
