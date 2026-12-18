source $::env(ECO_TCL_DIR)/eco_common.tcl
set out $::env(ECO_OUT_DIR)
read_db $::env(ECO_IN_ODB)
set db [ord::get_db]; set block [ord::get_db_block]; set dbu [$block getDbUnitsPerMicron]; set top [$block getName]
set fill_pats [env_or ECO_FILL_CELLS "gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*"]
remove_fillers
source $::env(ECO_TCL_DIR)/grt_setup.tcl
global_route -congestion_iterations 50 -allow_congestion
global_route -start_incremental -allow_congestion
set f [open $out/changes.tcl]; set nb 0; set nr 0
foreach line [split [read $f] "\n"] {
  if {$line eq ""} continue
  lassign $line kind a b x y
  if {$kind eq "resize"} {
    set i [$block findInst $a]; if {$i eq "NULL"} { set i [$block findInst [string map {[ \\[ ] \\]} $a]] }; if {$i eq "NULL"} { puts "missing $a"; exit 1 }
    $i swapMaster [$db findMaster $b]; incr nr
    if {$x ne ""} { $i setLocation $x $y }
  } elseif {$kind eq "move"} {
    [$block findInst $a] setLocation $x $y
  } else {
    set dnet [$block findNet $a]; if {$dnet eq "NULL"} { set dnet [$block findNet [string map {[ \\[ ] \\]} $a]] }; if {$dnet eq "NULL"} { puts "missing net $a"; exit 1 }
    set bi [odb::dbInst_create $block [$db findMaster gf180mcu_fd_sc_mcu7t5v0__buf_8] "slew_buf_$nb"]
    $bi setLocation [expr {int([lindex $b 0]*$dbu)}] [expr {int([lindex $b 1]*$dbu)}]
    $bi setPlacementStatus PLACED
    set nnet [odb::dbNet_create $block "slew_net_$nb"]
    set w [$dnet getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
    foreach itm [$dnet getITerms] { if {[$itm isInputSignal]} { $itm disconnect; $itm connect $nnet } }
    [$bi findITerm I] connect $dnet
    [$bi findITerm Z] connect $nnet
    incr nb
  }
}
puts "\[AP\] resized $nr, buffers $nb"
foreach i [$block getInsts] { set at([$i getName]) [$i getLocation] }
detailed_placement -max_displacement {800 500} {*}[env_or ECO_DPL_FLAGS ""]
foreach i [$block getInsts] {
  lassign $at([$i getName]) x y; lassign [$i getLocation] x1 y1
  if {$x != $x1 || $y != $y1} { puts "\[AP\] legaliser moved [$i getName] [[$i getMaster] getName] [expr {(abs($x1-$x)+abs($y1-$y))/double($dbu)}] um from [expr {$x/double($dbu)}] [expr {$y/double($dbu)}]" }
}
check_placement -verbose
global_route -end_incremental -allow_congestion
filler_placement $fill_pats
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VDD$} -power
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VNW$}
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VSS$} -ground
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VPW$}
global_connect
set obs [eco_m2_reroute_obstructions $block [env_or ECO_KEEPOUT_X_UM ""]]
detailed_route -droute_end_iter 32 -or_seed 42 -verbose 1 -output_drc $out/$top.drc
foreach o $obs { odb::dbObstruction_destroy $o }
puts "\[AP\] post antenna:"
check_antennas -verbose
write_db $out/$top.odb
write_verilog $out/$top.nl.v
write_verilog -include_pwr_gnd $out/$top.pnl.v
write_def $out/$top.def
