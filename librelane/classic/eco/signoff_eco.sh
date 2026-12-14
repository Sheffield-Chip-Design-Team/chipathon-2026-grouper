#!/bin/bash
# Sign off an ECO'd layout with the flow's own steps: LibreLane from
# OpenROAD.RCX to the end (RCX, STAPostPNR, Magic/KLayout streamout, Magic and
# KLayout DRC, spice extraction, Netgen LVS and the violation checkers), on a
# state built from a reference run's state with the ECO's views swapped in.
#
#   ECO_SIGN_ODB=<eco odb> ECO_SIGN_BASE=<dir> ECO_SIGN_CFG=<config yaml> \
#   ECO_SIGN_TAG=<run tag> SRC=/foss/designs/grouper bash eco/signoff_eco.sh
#
# ECO_SIGN_BASE holds the reference run's state_out.json from
# NN-odb-cellfrequencytables (the step before OpenROAD.RCX) and the files it
# needs that the ECO doesn't change: <design>.sdc, .vh, .h.json. Other jobs'
# run dirs aren't mounted, so these are copied in by hand.
# Results land in librelane/classic/runs/$ECO_SIGN_TAG of a copy of $SRC.
set -uo pipefail
: "${ECO_SIGN_ODB:?}" "${ECO_SIGN_BASE:?}" "${ECO_SIGN_CFG:?}" "${ECO_SIGN_TAG:?}" "${SRC:?}"
export PDK_ROOT=${PDK_ROOT:-/foss/pdks} PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
LL=${LL:-librelane}
WORK=/foss/runs/signoff-${JOB_ID:-manual}
mkdir -p $WORK/views && rm -rf $WORK/grouper
cp -a "$SRC/." $WORK/grouper/ || exit 1
V=$WORK/views
d=$(basename "$ECO_SIGN_ODB" .odb)

# The flow's views: nl (plain), pnl (with power), def, odb.
cp "$ECO_SIGN_ODB" $V/$d.odb || exit 1
cat > $V/views.tcl <<EOF
read_db $V/$d.odb
write_verilog $V/$d.nl.v
write_verilog -include_pwr_gnd $V/$d.pnl.v
write_def $V/$d.def
EOF
openroad -exit -no_splash $V/views.tcl > $V/views.log 2>&1 || { tail -20 $V/views.log; exit 1; }

python3 - "$ECO_SIGN_BASE" $V $d <<'EOF' || exit 1
import json, sys, os
base, v, d = sys.argv[1:]
s = json.load(open(os.path.join(base, "state_out.json")))
mine = {"odb": f"{v}/{d}.odb", "def": f"{v}/{d}.def", "nl": f"{v}/{d}.nl.v",
        "pnl": f"{v}/{d}.pnl.v", "sdc": f"{base}/{d}.sdc",
        "vh": f"{base}/{d}.vh", "json_h": f"{base}/{d}.h.json"}
for k in list(s):
    if k == "metrics":
        continue
    s[k] = mine.get(k)
    if s[k] and not os.path.exists(s[k]):
        sys.exit(f"missing {k}: {s[k]}")
json.dump(s, open(f"{v}/state_in.json", "w"), indent=1)
print({k: x for k, x in s.items() if k != "metrics"})
EOF

cd $WORK/grouper/librelane/classic || exit 1
$LL $ECO_SIGN_CFG --pdk $PDK --pdk-root $PDK_ROOT --manual-pdk --scl $STD_CELL_LIBRARY \
    --with-initial-state $V/state_in.json --from OpenROAD.RCX \
    --run-tag $ECO_SIGN_TAG --overwrite
rc=$?
ln -sfn $WORK/grouper/librelane/classic/runs/$ECO_SIGN_TAG /foss/runs/run
exit $rc
