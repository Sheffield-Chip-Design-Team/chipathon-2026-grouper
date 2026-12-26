source [file dirname [info script]]/sta.tcl
report_worst_slack -max
puts "PERIOD [get_property [get_clocks clk] period]"
set f [open $::env(OUT)/win_$::env(TAG).csv w]
puts $f "name,master,tmin,tmax,slew"
foreach inst [[ord::get_db_block] getInsts] {
  set n [$inst getName]; set m [[$inst getMaster] getName]
  set lo ""; set hi ""; set sl 0
  foreach it [$inst getITerms] {
    if {![$it isOutputSignal]} continue
    set p [sta::find_pin [$it getName]]
    if {$p eq "NULL" || $p eq ""} continue
    foreach pr {arrival_min_rise arrival_min_fall} { if {![catch {set v [get_property $p $pr]}] && [string is double -strict $v] && abs($v) < 1e6} { if {$lo eq "" || $v < $lo} { set lo $v } } }
    foreach pr {arrival_max_rise arrival_max_fall} { if {![catch {set v [get_property $p $pr]}] && [string is double -strict $v] && abs($v) < 1e6} { if {$hi eq "" || $v > $hi} { set hi $v } } }
    foreach pr {slew_max_rise slew_max_fall} { if {![catch {set v [get_property $p $pr]}] && [string is double -strict $v] && $v > $sl && $v < 1e6} { set sl $v } }
  }
  puts $f "$n,$m,$lo,$hi,$sl"
}
close $f
