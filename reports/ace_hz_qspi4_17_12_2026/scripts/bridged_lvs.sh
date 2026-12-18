#!/bin/bash
# LVS of the file that ships: magic extracts final/gds (the bridged GDS, SRAM
# macros abstract, as the flow does), netgen compares it with final/pnl.
# Local version of reports/ace_hz_hzfix_15_12_2026/scripts/hzfix_check.sh (LVS part).
#   reports/ace_hz_qspi4_17_12_2026/scripts/bridged_lvs.sh [workdir]
set -uo pipefail
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
G=$(cd "$(dirname "$0")/../../.." && pwd)
export PDK_ROOT=$G/../../../gf180mcu PDK=gf180mcuD
[ -d $PDK_ROOT/$PDK ] || export PDK_ROOT=/Users/el1mre/Documents/Grouper/gf180mcu
SCL=gf180mcu_fd_sc_mcu7t5v0; P=$PDK_ROOT/$PDK; TOP=grouper_soc_chip_core
SRAM=gf180mcu_ocd_ip_sram__sram1024x8m8wm1
GDS=$G/final/gds/$TOP.gds
W=${1:-$G/build/bridged_lvs}; mkdir -p $W; cd $W
echo "GDS sha256: $(shasum -a 256 $GDS | cut -d' ' -f1)"
cat > extract.tcl <<EOT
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
ext2spice -o $W/$TOP.spice $TOP.ext
quit -noprompt
EOT
magic -dnull -noconsole -rcfile $P/libs.tech/magic/$PDK.magicrc extract.tcl > extract.log 2>&1
echo "magic exit $?" | tee -a extract.log
cat > lvs.tcl <<EOT
set c1 [readnet spice $W/$TOP.spice]
set c2 [readnet verilog /dev/null]
readnet spice $P/libs.ref/$SCL/spice/$SCL.spice \$c2
readnet verilog $G/final/pnl/$TOP.pnl.v \$c2
lvs "\$c1 $TOP" "\$c2 $TOP" $P/libs.tech/netgen/${PDK}_setup.tcl $W/lvs.rpt -blackbox -json
EOT
netgen -batch source lvs.tcl > lvs.log 2>&1
echo "netgen exit $?" | tee -a lvs.log
grep -E 'Final result|Circuits match|do not match|Number of (devices|nets)' lvs.rpt | tail -6
