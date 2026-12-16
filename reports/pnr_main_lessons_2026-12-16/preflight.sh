#!/bin/bash
set -euo pipefail
export PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0 OMP_NUM_THREADS=7
tar -xzf /foss/designs/source.tgz -C /foss/runs
cp -a /foss/designs/seed/. /foss/runs/grouper/
cd /foss/runs/grouper/librelane/classic
python3 scripts/test_timing_derate.py
PKG=$(python3 -c 'import librelane,os;print(os.path.dirname(librelane.__file__))')
mkdir -p /foss/runs/pylib
cp -a "$PKG" /foss/runs/pylib/
python3 scripts/patch_cts_icg.py /foss/runs/pylib/librelane/scripts/openroad/cts.tcl
python3 scripts/patch_diode_pdn_guard.py /foss/runs/pylib/librelane/scripts/openroad
export PYTHONPATH=/foss/runs/pylib:${PYTHONPATH:-}
set +e
timeout --signal=TERM --kill-after=30s 20m librelane config_ace_hz.yaml --pdk "$PDK" --pdk-root "$PDK_ROOT" --manual-pdk --scl "$STD_CELL_LIBRARY" --jobs 7 --with-initial-state /foss/runs/grouper/librelane/classic/runs/cts_seed/18-odb-customioplacement/state_out.json --from Odb.ApplyDEFTemplate --to OpenROAD.DetailedPlacement --run-tag main_lessons_placement --overwrite > /foss/runs/preflight.log 2>&1
RC=$?
echo "$RC" > /foss/runs/preflight.exit
exit "$RC"
