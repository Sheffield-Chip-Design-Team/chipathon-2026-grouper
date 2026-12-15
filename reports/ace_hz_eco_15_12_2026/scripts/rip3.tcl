read_db build/eco_up/grouper_soc_chip_core.odb
set block [ord::get_db_block]; set db [ord::get_db]; set dbu [$block getDbUnitsPerMicron]
source librelane/classic/eco/grt_setup.tcl
set_routing_layers -signal Metal3-Metal5 -clock Metal2-Metal5
global_route -start_incremental -allow_congestion
set n [$block findNet net1565]
set w [$n getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
# touch a pin so incremental GRT marks the net dirty and re-guides it
set nn2 [odb::dbNet_create $block net1565_r]
foreach itm [$n getITerms] { $itm disconnect; $itm connect $nn2 }
odb::dbNet_destroy $n
set n $nn2
global_route -end_incremental -allow_congestion
set g [llength [$n getGuides]]; puts "net1565 guides $g"
if {$g == 0} { puts "FATAL no guides"; exit 1 }
foreach gd [$n getGuides] { puts "guide [[$gd getLayer] getName] [[$gd getBox] dx] x [[$gd getBox] dy]" }
set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set m2 [[$db getTech] findLayer Metal2]; set die [$block getDieArea]; set obs {}
foreach {a b} {290.92 295.96 651.56 656.60 1463.00 1468.04} {
  lappend obs [odb::dbObstruction_create $block $m2 [expr {round($a*$dbu)}] [$die yMin] [expr {round($b*$dbu)}] [$die yMax]] }
detailed_route -droute_end_iter 32 -or_seed 7 -verbose 1 -output_drc build/eco_final/drc.rpt
foreach o $obs { odb::dbObstruction_destroy $o }
if {[$n getWire] eq "NULL"} { puts "FATAL net1565 has no wire"; exit 1 }
# every signal net with >=2 pins must have a wire
set open 0
foreach nn [$block getNets] {
  if {[$nn getSigType] in {POWER GROUND}} continue
  if {[llength [$nn getITerms]] + [llength [$nn getBTerms]] >= 2 && [$nn getWire] eq "NULL"} { incr open; puts "OPEN [$nn getName]" }
}
puts "nets without wire: $open"
if {$open} { exit 1 }
check_antennas -verbose
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VDD$} -power
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VNW$}
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VSS$} -ground
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VPW$}
global_connect
write_db build/eco_final/grouper_soc_chip_core.odb
write_verilog build/eco_final/grouper_soc_chip_core.nl.v
write_verilog -include_pwr_gnd build/eco_final/grouper_soc_chip_core.pnl.v
write_def build/eco_final/grouper_soc_chip_core.def
