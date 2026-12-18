#!/bin/bash
# Sign off an ECO'd layout with the flow's own steps: LibreLane from the
# post-route OpenROAD.CheckAntennas-1 to the end (antenna check, TR DRC and
# disconnected-pin checkers, fill, RCX, STAPostPNR, Magic/KLayout streamout,
# Magic and KLayout DRC, spice extraction, Netgen LVS and the violation
# checkers), on a state built from a reference run's state with the ECO's
# views swapped in.
#
# Resuming later, at OpenROAD.RCX, carries the base run's antenna, route-DRC
# and disconnected-pin metrics forward instead of measuring the ECO'd layout:
# a timing-ECO reroute signed off "antenna 0" that way with 23 violating
# nets (#47). ECO_SIGN_FROM overrides the step. OpenROAD.CheckAntennas
# without "-1" is the post-GRT check, and would re-run RepairDesignPostGRT.
#
#   ECO_SIGN_ODB=<eco odb> ECO_SIGN_BASE=<dir> ECO_SIGN_CFG=<config yaml> \
#   ECO_SIGN_TAG=<run tag> ECO_SIGN_DRC=<eco .drc report> \
#   SRC=/foss/designs/grouper bash eco/signoff_eco.sh
#
# ECO_SIGN_BASE holds the reference run's state_out.json from
# NN-odb-removeroutingobstructions (the step before OpenROAD.CheckAntennas-1)
# and the files it needs that the ECO doesn't change: <design>.sdc, .vh,
# .h.json. Other jobs' run dirs aren't mounted, so these are copied in by
# hand.
# Results land in librelane/classic/runs/$ECO_SIGN_TAG of a copy of $SRC.
set -uo pipefail
: "${ECO_SIGN_ODB:?}" "${ECO_SIGN_BASE:?}" "${ECO_SIGN_CFG:?}" "${ECO_SIGN_TAG:?}" "${SRC:?}"
: "${ECO_SIGN_DRC:?route DRC report of the last ECO detailed_route}"
export PDK_ROOT=${PDK_ROOT:-/foss/pdks} PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
LL=${LL:-librelane}
FROM=${ECO_SIGN_FROM:-OpenROAD.CheckAntennas-1}
WORK=/Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi2/signoff-${ECO_SIGN_TAG}
mkdir -p $WORK/views && rm -rf $WORK/grouper
rsync -a --exclude=.git --exclude=librelane/classic/runs/ --exclude=build/ "$SRC/" $WORK/grouper/ || exit 1
V=$WORK/views
d=$(basename "$ECO_SIGN_ODB" .odb)

# The ECO scripts run the image's default openroad, which writes odb schema
# 0.141; LibreLane runs /foss/tools/openroad-librelane, which reads only up to
# 0.126 (job 10267). Hand the layout over as DEF and rebuild the odb with
# LibreLane's openroad, then write the flow's views from that: nl (plain),
# pnl (with power), def, odb.
OR_NEW=${ECO_OPENROAD:-openroad}
OR_LL=${ECO_OPENROAD_LL:-openroad}
printf 'read_db %s\nwrite_def %s\n' "$ECO_SIGN_ODB" $V/eco.def > $V/to_def.tcl
$OR_NEW -exit -no_splash $V/to_def.tcl > $V/to_def.log 2>&1 || { tail -20 $V/to_def.log; exit 1; }
REF=$PDK_ROOT/$PDK/libs.ref
SRAM=$WORK/grouper/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1.lef
{
  echo "read_lef $REF/$STD_CELL_LIBRARY/techlef/${STD_CELL_LIBRARY}__nom.tlef"
  echo "read_lef $REF/$STD_CELL_LIBRARY/lef/$STD_CELL_LIBRARY.lef"
  for l in $REF/gf180mcu_fd_io/lef/*.lef; do echo "read_lef $l"; done
  echo "read_lef $SRAM"
  echo "read_def $V/eco.def"
  # The DEF round trip drops the odb's global-connect rules. Re-tie every
  # std cell's power pins (the gf180mcu PDN's own mapping), so a filler an ECO
  # placed after global_connect isn't left unconnected (job 10269, LVS).
  echo 'add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VDD$} -power'
  echo 'add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VNW$} -power'
  echo 'add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VSS$} -ground'
  echo 'add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VPW$} -ground'
  # An ECO that started from the DetailedRouting odb still carries the
  # config's ROUTING_OBSTRUCTIONS over the PDN stripes. The flow strips them
  # in Odb.RemoveRoutingObstructions; left in, IR drop reports every stripe
  # shorted to an obstruction and fails PSM-0069 on VDD.
  echo 'foreach o [[ord::get_db_block] getObstructions] { odb::dbObstruction_destroy $o }'
  echo 'global_connect'
  echo "write_db $V/$d.odb"
  echo "write_verilog $V/$d.nl.v"
  echo "write_verilog -include_pwr_gnd $V/$d.pnl.v"
  echo "write_def $V/$d.def"
} > $V/views.tcl
$OR_LL -exit -no_splash $V/views.tcl > $V/views.log 2>&1 || { tail -20 $V/views.log; exit 1; }
grep -E "ERROR|Error" $V/views.log && exit 1

python3 - "$ECO_SIGN_BASE" $V $d "$ECO_SIGN_DRC" <<'EOF' || exit 1
import json, sys, os
base, v, d, drc = sys.argv[1:]
s = json.load(open(os.path.join(base, "state_out.json")))
# route__drc_errors comes from DetailedRouting, before the resume point, so
# the state would carry the base run's count into Checker.TrDRC. Take it from
# the ECO's last detailed_route report instead.
s["metrics"]["route__drc_errors"] = open(drc).read().count("violation type")
print("route__drc_errors", s["metrics"]["route__drc_errors"], "from", drc)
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
    --with-initial-state $V/state_in.json --from $FROM \
    --run-tag $ECO_SIGN_TAG --overwrite
rc=$?
# The flow reports antenna violations but does not fail on them: fail here,
# from the count the post-route step measured on this layout.
python3 - runs/$ECO_SIGN_TAG <<'PY' || { [ $rc -eq 0 ] && rc=1; }
import glob, json, sys
f = sorted(glob.glob(sys.argv[1] + "/*-openroad-checkantennas-1/state_out.json"))
if not f:
    sys.exit("no post-route antenna step in this run (resumed past it?)")
n = json.load(open(f[-1]))["metrics"].get("route__antenna_violation__count")
print(f"post-route antenna violations: {n}")
sys.exit(1 if n else 0)
PY
ln -sfn $WORK/grouper/librelane/classic/runs/$ECO_SIGN_TAG /Users/el1mre/Documents/Grouper/build/wt/qspi-int/build/pnr_qspi2/run
exit $rc
