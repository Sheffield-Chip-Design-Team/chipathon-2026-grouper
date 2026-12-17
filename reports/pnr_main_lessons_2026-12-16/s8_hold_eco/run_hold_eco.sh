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
openroad -version
ECO_IN_ODB=/foss/designs/probe_input/grouper_soc_chip_core.odb
export ECO_IN_ODB ECO_USE_SPEF=1 ECO_FULL_GRT=1 ECO_SAVE_PRE_DPL=1
for C in nom_tt_025C_3v30 min_ff_n40C_3v60 max_ss_125C_3v00; do
    export "ECO_SPEF_$C=/foss/designs/probe_input/grouper_soc_chip_core.$C.spef"
done
SELECTED=
for ROUND in 1 2 3; do
    OUT=/foss/runs/round$ROUND
    mkdir -p "$OUT"
    export ECO_SDC=/foss/designs/timing_ss8.sdc ECO_OUT_DIR=$OUT/hold
    if [ "$ROUND" -eq 2 ]; then export ECO_HOLD_MARGIN=0.8; fi
    if [ "$ROUND" -eq 3 ]; then export ECO_HOLD_MARGIN=1.1; fi
    echo "HOLD_ECO_START round=$ROUND margin=$ECO_HOLD_MARGIN $(date --iso-8601=seconds)"
    timeout --signal=TERM --kill-after=20s 45m "${OR[@]}" "$E/timing_eco.tcl" > "$OUT/hold.log" 2>&1
    RC=$?; echo "$RC" > "$OUT/hold.exit"
    [ "$RC" -eq 0 ] && [ -s "$OUT/hold/$TOP.odb" ] || { tail -30 "$OUT/hold.log"; exit 1; }
    export ECO_IN_ODB=$OUT/hold/$TOP.odb
    CHECK_ODB=$ECO_IN_ODB "${OR[@]}" /foss/designs/check_guard.tcl > "$OUT/guard_hold.log" 2>&1 || { cat "$OUT/guard_hold.log"; exit 1; }
    echo "ANTENNA_ECO_START round=$ROUND $(date --iso-8601=seconds)"
    ECO_OUT_DIR=$OUT/antenna ECO_NAME_BASE=S8_EXT_R$ROUND timeout --signal=TERM --kill-after=20s 45m bash "$E/antenna_eco.sh" > "$OUT/antenna.log" 2>&1
    RC=$?; echo "$RC" > "$OUT/antenna.exit"
    [ "$RC" -eq 0 ] || { tail -30 "$OUT/antenna.log"; exit 1; }
    CANDIDATE=$(readlink -f "$OUT/antenna/final")
    export ECO_IN_ODB=$CANDIDATE/$TOP.odb
    CHECK_ODB=$ECO_IN_ODB "${OR[@]}" /foss/designs/check_guard.tcl > "$OUT/guard_antenna.log" 2>&1 || { cat "$OUT/guard_antenna.log"; exit 1; }
    mkdir -p "$OUT/sta"
    for CORNER in nom_tt_025C_3v30 min_ff_n40C_3v60 max_ss_125C_3v00; do
        SDC=/foss/designs/timing_10m.sdc
        [ "$CORNER" = max_ss_125C_3v00 ] && SDC=/foss/designs/timing_ss8.sdc
        ECO_SDC=$SDC ECO_CORNER=$CORNER ECO_OUT_DIR=$OUT/sta "${OR[@]}" "$E/rcx_sta.tcl" > "$OUT/sta/rcx_sta.$CORNER.log" 2>&1 || { tail -30 "$OUT/sta/rcx_sta.$CORNER.log"; exit 1; }
    done
    python3 /foss/designs/check_metrics.py "$OUT/sta"
    METRICS_RC=$?
    for C in nom_tt_025C_3v30 min_ff_n40C_3v60 max_ss_125C_3v00; do
        export "ECO_SPEF_$C=$OUT/sta/$TOP.$C.spef"
    done
    if [ "$METRICS_RC" -eq 0 ]; then SELECTED=$CANDIDATE; break; fi
    echo "HOLD_ECO_NEEDS_ANOTHER_ROUND $ROUND"
done
[ -n "$SELECTED" ] || { echo "No ECO candidate met timing targets"; exit 3; }
echo "$SELECTED" > /foss/runs/selected_candidate.txt
echo "$OUT" > /foss/runs/selected_round.txt
# Re-run all post-route physical checks and extraction using LibreLane's backend.
cd "$G/librelane/classic" || exit 1
cp /foss/designs/config_s8.yaml config_s8_eco.yaml
python3 - <<'PY_CFG'
from pathlib import Path
import re
s=Path('config_s8_eco.yaml').read_text()
Path('config_s8_eco_ss8.yaml').write_text(re.sub(r'^CLOCK_PERIOD:.*$', 'CLOCK_PERIOD: 125', s, flags=re.M))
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
# Verify the SS8 operating point on the final signoff netlist and extracted SPEFs.
python3 - <<'PY'
from pathlib import Path
import re
p=Path('config_s8_eco.yaml');s=p.read_text();Path('config_s8_eco_ss8.yaml').write_text(re.sub(r'^CLOCK_PERIOD:.*$','CLOCK_PERIOD: 125',s,flags=re.M))
PY
cd "$(dirname "$(dirname "$RUN")")" || exit 1
RCX=$(find "$RUN" -maxdepth 2 -path '*-openroad-rcx/state_out.json' -print -quit)
if [ -n "$RCX" ]; then
    librelane config_s8_eco_ss8.yaml --pdk "$PDK" --pdk-root "$PDK_ROOT" --manual-pdk --scl "$STD_CELL_LIBRARY" --jobs 7 --with-initial-state "$RCX" --from OpenROAD.STAPostPNR --to OpenROAD.STAPostPNR --run-tag s8_hold_eco_ss8 --overwrite > /foss/runs/ss8.log 2>&1
    echo "$?" > /foss/runs/ss8.exit
fi
echo "S8_ECO_SIGNOFF_RESULT $SIGN_RC"
exit "$SIGN_RC"
