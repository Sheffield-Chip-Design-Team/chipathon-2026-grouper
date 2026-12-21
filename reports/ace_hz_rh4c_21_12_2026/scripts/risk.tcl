foreach l $::env(RISK_LIBS) { read_liberty $l }
read_db $::env(ODB)
read_sdc $::env(SDCF)
read_spef $::env(SPEF)
report_worst_slack -max
set f [open $::env(OUTF) w]
foreach inst [[ord::get_db_block] getInsts] {
  set m [$inst getMaster]; set mn [$m getName]
  if {[$m isBlock] || [$inst getPlacementStatus] ne "PLACED"} continue
  if {[regexp {fill|endcap|antenna|tie|dff|latq|icg|clk|dly|hold} $mn]} continue
  set n [$inst getName]; set sl 1e9; set osl 0; set isl 0; set fo 0; set ck 0
  foreach it [$inst getITerms] {
    if {![$it isInputSignal] && ![$it isOutputSignal]} continue
    set p [sta::find_pin [$it getName]]; if {$p eq "NULL" || $p eq ""} continue
    if {[get_property $p is_clock] } { set ck 1 }
    foreach pr {slack_max_rise slack_max_fall} { if {![catch {set v [get_property $p $pr]}] && [string is double -strict $v] && $v < $sl} { set sl $v } }
    set s 0; foreach pr {slew_max_rise slew_max_fall} { if {![catch {set v [get_property $p $pr]}] && [string is double -strict $v] && $v > $s && $v < 1e6} { set s $v } }
    if {[$it isOutputSignal]} { set osl $s; set nn [$it getNet]; if {$nn eq "NULL"} { set fo 99 } else { set fo [expr {[llength [$nn getITerms]]-1}] } } elseif {$s > $isl} { set isl $s }
  }
  puts $f "$n $mn $sl $osl $isl $fo $ck"
}
close $f
