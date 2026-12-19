# Clock-net max-cap ECO: for each clock net over the 0.2 pF design limit,
# clone its driver (same master, same input net) and split the loads by
# location, so the tree keeps its number of levels. Clock gates (icgtp) are
# upsized instead. Then legalise, reroute and write.
# Env: ECO_IN_ODB ECO_OUT_DIR CLK_LIST (lines: net master inst cap_pF) CLK_TARGET (pF per driver)
source $::env(ECO_TCL_DIR)/eco_common.tcl
set out $::env(ECO_OUT_DIR); file mkdir $out
read_db $::env(ECO_IN_ODB)
set db [ord::get_db]; set block [ord::get_db_block]; set dbu [$block getDbUnitsPerMicron]; set top [$block getName]
set target [env_or CLK_TARGET 0.16]
set fill_pats [env_or ECO_FILL_CELLS "gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*"]
remove_fillers
source $::env(ECO_TCL_DIR)/grt_setup.tcl
global_route -congestion_iterations 50 -allow_congestion
global_route -start_incremental -allow_congestion

proc loc {it} {
  global dbu
  set i [$it getInst]; set b [$i getBBox]
  return [list [expr {([$b xMin]+[$b xMax])/2}] [expr {([$b yMin]+[$b yMax])/2}]]
}
set nc 0; set nr 0
set f [open $::env(CLK_LIST)]
foreach line [split [read $f] "\n"] {
  if {$line eq ""} continue
  lassign $line nname mname iname cap
  set inst [$block findInst $iname]; if {$inst eq "NULL"} { puts "missing $iname"; exit 1 }
  if {[string match *icgtp* $mname]} {
    regexp {^(.*)_([0-9]+)$} $mname -> base sz
    foreach s {2 4} { if {$s > $sz && [$db findMaster ${base}_$s] ne "NULL"} { $inst swapMaster [$db findMaster ${base}_$s]; incr nr; puts "\[CK\] upsize $iname -> ${base}_$s"; break } }
    continue
  }
  set n [expr {int(ceil($cap / $target))}]
  if {$n < 2} { set n 2 }
  set net [$block findNet $nname]
  set inet [[$inst findITerm I] getNet]
  set loads {}
  foreach it [$net getITerms] { if {[$it isInputSignal] || [[$it getMTerm] getIoType] eq "INPUT"} { if {[$it getInst] ne $inst} { lappend loads $it } } }
  if {[llength $loads] < $n} { set n [llength $loads] }
  if {$n < 2} { puts "\[CK\] skip $nname: [llength $loads] load(s)"; continue }
  # split along the wider axis into n equal-count groups
  set xs {}; set ys {}
  foreach it $loads { lassign [loc $it] x y; lappend xs $x; lappend ys $y }
  set ax [expr {([tcl::mathfunc::max {*}$xs]-[tcl::mathfunc::min {*}$xs]) >= ([tcl::mathfunc::max {*}$ys]-[tcl::mathfunc::min {*}$ys]) ? 0 : 1}]
  set keyed {}
  foreach it $loads { lappend keyed [list [lindex [loc $it] $ax] $it] }
  set keyed [lsort -integer -index 0 $keyed]
  set per [expr {int(ceil([llength $keyed] / double($n)))}]
  set m [$inst getMaster]
  for {set g 0} {$g < $n} {incr g} {
    set grp [lrange $keyed [expr {$g*$per}] [expr {($g+1)*$per-1}]]
    if {![llength $grp]} continue
    set sx 0; set sy 0
    foreach k $grp { lassign [loc [lindex $k 1]] x y; set sx [expr {$sx+$x}]; set sy [expr {$sy+$y}] }
    set cx [expr {$sx/[llength $grp]}]; set cy [expr {$sy/[llength $grp]}]
    if {$g == 0} {
      $inst setLocation $cx $cy; $inst setPlacementStatus PLACED
      continue
    }
    set ci [odb::dbInst_create $block $m "clkclone_${nc}"]
    if {$ci eq "NULL"} { puts "cannot create clkclone_${nc}"; exit 1 }
    $ci setLocation $cx $cy; $ci setPlacementStatus PLACED
    set cn [odb::dbNet_create $block "clkclone_net_${nc}"]
    $cn setSigType CLOCK
    [$ci findITerm I] connect $inet
    [$ci findITerm Z] connect $cn
    foreach k $grp { set it [lindex $k 1]; $it disconnect; $it connect $cn }
    incr nc
  }
  set w [$net getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
  set w [$inet getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
  puts "\[CK\] $nname cap $cap -> $n drivers"
}
close $f
puts "\[CK\] clones $nc, upsized $nr"
detailed_placement -max_displacement {800 500} {*}[env_or ECO_DPL_FLAGS ""]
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
check_antennas -verbose
write_db $out/$top.odb
write_verilog $out/$top.nl.v
write_verilog -include_pwr_gnd $out/$top.pnl.v
write_def $out/$top.def
