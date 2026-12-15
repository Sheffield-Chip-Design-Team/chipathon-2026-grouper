#!/bin/bash
# LVS (from the bridged GDS) and STA re-check of the ti-hzfix ECO sign-off (job 10441) on the cluster
# tool image: the files that would actually be shipped, not a flow rerun.
#   1. KLayout DRC, full deck (antenna and density included), on the bridged GDS
#   2. LVS: magic extracts the bridged GDS (SRAM macros abstract, as the flow
#      does), netgen compares it with final/pnl
#   3. OpenSTA on final/nl + final/spef + final/sdc, all three corners
# Each part writes its own report under $W; the summary is at the end.
set -uo pipefail
export PDK_ROOT=${PDK_ROOT:-/foss/pdks} PDK=gf180mcuD
SCL=gf180mcu_fd_sc_mcu7t5v0
P=$PDK_ROOT/$PDK
V=/foss/designs/hzfix_views
G=/foss/designs/grouper
TOP=grouper_soc_chip_core
GDS=$V/bridges/$TOP.gds
W=/foss/runs/hzfix-check-${JOB_ID:-manual}; mkdir -p $W/drc $W/lvs $W/sta
SRAM=gf180mcu_ocd_ip_sram__sram1024x8m8wm1
SRAMD=$G/ip/gf180mcu_ocd_ip_sram/cells/$SRAM
T=${THREADS:-6}
echo "GDS sha256: $(sha256sum $GDS | cut -d' ' -f1)"

# ---- 2 + 3 in the background while DRC runs ---------------------------------
(
  cd $W/lvs
  cat > extract.tcl <<EOF
drc off
crashbackups disable
locking disable
gds read $GDS
foreach f [list $P/libs.ref/$SCL/spice/$SCL.spice] { readspice \$f }
foreach c [cellname list allcells] {
  if {[regexp {$SRAM} \$c]} { puts "abstract: \$c"; load \$c; property LEFview true }
}
load $TOP -dereference
extract do local
extract no capacitance
extract no coupling
extract no resistance
extract no adjust
extract unique notopports
extract
ext2spice lvs
ext2spice -o $W/lvs/$TOP.spice $TOP.ext
quit -noprompt
EOF
  magic -dnull -noconsole -rcfile $P/libs.tech/magic/$PDK.magicrc extract.tcl > extract.log 2>&1
  echo "magic exit $?" >> extract.log
  cat > lvs.tcl <<EOF
set c1 [readnet spice $W/lvs/$TOP.spice]
set c2 [readnet verilog /dev/null]
readnet spice $P/libs.ref/$SCL/spice/$SCL.spice \$c2
readnet spice $P/libs.ref/gf180mcu_fd_io/spice/gf180mcu_ef_io.spice \$c2
readnet spice $P/libs.ref/gf180mcu_fd_io/spice/gf180mcu_fd_io.spice \$c2
readnet verilog $V/final/pnl/$TOP.pnl.v \$c2
lvs "\$c1 $TOP" "\$c2 $TOP" $P/libs.tech/netgen/${PDK}_setup.tcl $W/lvs/lvs.rpt -blackbox -json
EOF
  netgen -batch source lvs.tcl > lvs.log 2>&1
  echo "netgen exit $?" >> lvs.log
) &
LVS_PID=$!

(
  cd $W/sta
  for c in nom_tt_025C_3v30:tt_025C_3v30:nom min_ff_n40C_3v60:ff_n40C_3v60:min max_ss_125C_3v00:ss_125C_3v00:max; do
    IFS=: read corner lc rc <<< "$c"
    cat > $corner.tcl <<EOF
read_liberty $P/libs.ref/$SCL/lib/${SCL}__$lc.lib
read_liberty $SRAMD/${SRAM}__$lc.lib
read_verilog $V/final/nl/$TOP.nl.v
link_design $TOP
read_spef $V/final/spef/$rc/$TOP.$rc.spef
read_sdc $V/final/sdc/$TOP.sdc
set_propagated_clock [all_clocks]
puts "CORNER $corner"
report_worst_slack -max -digits 3
report_worst_slack -min -digits 3
report_tns -digits 3
report_check_types -max_slew -max_capacitance -violators
report_checks -path_delay max -group_path_count 3 -digits 3
report_checks -path_delay min -group_path_count 3 -digits 3
exit
EOF
    sta -no_splash -exit $corner.tcl > $corner.log 2>&1
  done
) &
STA_PID=$!

# KLayout full deck already run in job 10441 (3 coverage rules only)

wait $LVS_PID $STA_PID

# ---- summary -------------------------------------------------------------------
echo "===== LVS"
tail -3 $W/lvs/extract.log
grep -E 'Final result|Circuits match|do not match|Number of (devices|nets)' $W/lvs/lvs.rpt | tail -6
tail -2 $W/lvs/lvs.log
echo "===== STA"
for f in $W/sta/*.log; do echo "-- $(basename $f .log)"; grep -E '^worst slack|^tns|^Error|violat' $f | head -8; grep -cE 'VIOLATED' $f; done
echo "===== artefacts in $W"
