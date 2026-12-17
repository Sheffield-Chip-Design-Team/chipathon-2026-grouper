#!/bin/bash
set -uo pipefail
export PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0 OMP_NUM_THREADS=7
TOP=grouper_soc_chip_core
G=/foss/runs/grouper
tar -xzf /foss/designs/source.tgz -C /foss/runs || exit 1
cp -a /foss/designs/eco/. "$G/librelane/classic/eco/" || exit 1
E=$G/librelane/classic/eco
P=$PDK_ROOT/$PDK
SC=$P/libs.ref/$STD_CELL_LIBRARY/lib/$STD_CELL_LIBRARY
IO=$P/libs.ref/gf180mcu_fd_io/lib/gf180mcu_fd_io
SRAM=$G/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
RULES=$P/libs.tech/librelane/rules.openrcx.gf180mcuD
export ECO_TCL_DIR=$E ECO_THREADS=7 ECO_SDC=/foss/designs/timing_ss8.sdc
export ECO_LIBS_nom_tt_025C_3v30="${SC}__tt_025C_3v30.lib ${SRAM}__tt_025C_3v30.lib"
export ECO_LIBS_min_ff_n40C_3v60="${SC}__ff_n40C_3v60.lib ${SRAM}__ff_n40C_3v60.lib"
export ECO_LIBS_max_ss_125C_3v00="${SC}__ss_125C_3v00.lib ${SRAM}__ss_125C_3v00.lib"
export ECO_RCX_RULES_nom_tt_025C_3v30=$RULES.nom ECO_RCX_RULES_min_ff_n40C_3v60=$RULES.min ECO_RCX_RULES_max_ss_125C_3v00=$RULES.max
export ECO_KC_nom_tt_025C_3v30=2.38 ECO_KC_min_ff_n40C_3v60=2.09 ECO_KC_max_ss_125C_3v00=3.0
export ECO_HOLD_ONLY=1 ECO_HOLD_MARGIN=0.5 ECO_SETUP_MARGIN=0.25 ECO_DPL_FLAGS="-incremental -use_negotiation" ECO_ROUNDS=5 ECO_BLOCK_M2_STRIPES=1
OR=(openroad -exit -no_splash -threads 7)
TOP=grouper_soc_chip_core
SELECTED=/foss/designs/candidate
# Re-run all post-route physical checks and extraction using LibreLane's backend.
cd "$G/librelane/classic" || exit 1
cp /foss/designs/config_s8.yaml config_s8_eco.yaml
python3 - <<'PY_CFG'
from pathlib import Path
import re
s=Path('config_s8_eco.yaml').read_text()
Path('config_s8_eco_ss7.yaml').write_text(re.sub(r'^CLOCK_PERIOD:.*$', 'CLOCK_PERIOD: 142.857', s, flags=re.M))
PY_CFG
PKG=$(python3 -c 'import librelane,os;print(os.path.dirname(librelane.__file__))') || exit 1
mkdir -p /foss/runs/pylib
cp -a "$PKG" /foss/runs/pylib/
python3 scripts/patch_cts_icg.py /foss/runs/pylib/librelane/scripts/openroad/cts.tcl --no-dummy-loads
python3 scripts/patch_diode_pdn_guard.py /foss/runs/pylib/librelane/scripts/openroad
export PYTHONPATH=/foss/runs/pylib:${PYTHONPATH:-}
export LL="librelane --jobs 7"
ECO_SIGN_ODB=$SELECTED/$TOP.odb ECO_SIGN_BASE=/foss/designs/signoff_base ECO_SIGN_CFG=config_s8_eco.yaml ECO_SIGN_TAG=s8_hold_eco_signoff ECO_SIGN_DRC=$SELECTED/$TOP.drc SRC=$G \
    timeout --signal=TERM --kill-after=20s 45m bash "$E/signoff_eco.sh" > /foss/runs/signoff.log 2>&1
SIGN_RC=$?; echo "$SIGN_RC" > /foss/runs/signoff.exit
RUN=$(readlink -f /foss/runs/run)
echo "$RUN" > /foss/runs/signoff_run_path.txt
[ -d "$RUN" ] || { tail -30 /foss/runs/signoff.log; exit 1; }
# Verify the SS7 operating point on the final signoff netlist and extracted SPEFs.
python3 - <<'PY'
from pathlib import Path
import re
p=Path('config_s8_eco.yaml');s=p.read_text();Path('config_s8_eco_ss7.yaml').write_text(re.sub(r'^CLOCK_PERIOD:.*$','CLOCK_PERIOD: 142.857',s,flags=re.M))
PY
cd "$(dirname "$(dirname "$RUN")")" || exit 1
RCX=$(find "$RUN" -maxdepth 2 -path '*-openroad-rcx/state_out.json' -print -quit)
if [ -n "$RCX" ]; then
    librelane config_s8_eco_ss7.yaml --pdk "$PDK" --pdk-root "$PDK_ROOT" --manual-pdk --scl "$STD_CELL_LIBRARY" --jobs 7 --with-initial-state "$RCX" --from OpenROAD.STAPostPNR --to OpenROAD.STAPostPNR --run-tag s8_hold_eco_ss7 --overwrite > /foss/runs/ss7.log 2>&1
    echo "$?" > /foss/runs/ss7.exit
fi
echo "S8_ECO_SIGNOFF_RESULT $SIGN_RC"
exit "$SIGN_RC"
