# Build drv_gap_eco.tcl's change list from sign-off parasitics at max_ss.
#  - max-slew nets: resize the driver to the size at least 4x larger (else the largest).
#  - max-cap nets driven by a buffer or inverter: split the driver into
#    ceil(cap / CAP_TARGET) copies. Other drivers are resized only if slew-violating.
# Env: ECO_IN_ODB ECO_OUT_DIR ECO_TCL_DIR DRV_SPEF ECO_LIBS_max_ss_125C_3v00 ECO_SDC [CAP_TARGET 0.18]
source $::env(ECO_TCL_DIR)/eco_common.tcl
set c max_ss_125C_3v00
set out $::env(ECO_OUT_DIR); file mkdir $out
eco_load $::env(ECO_IN_ODB) [list $c]
read_spef -corner $c $::env(DRV_SPEF)
set_propagated_clock [all_clocks]
set db [ord::get_db]
set target [env_or CAP_TARGET 0.18]
proc viol {kind} {
  global c out
  report_check_types -max_$kind -violators -corner $c > $out/$kind.rpt
  set f [open $out/$kind.rpt]; set r [read $f]; close $f
  set res {}
  foreach l [split $r "\n"] {
    if {![string match *VIOLATED* $l]} continue
    set p [get_pins -quiet [lindex $l 0]]; if {$p eq ""} continue
    foreach n [get_nets -quiet -of_objects $p] { dict set res [get_full_name $n] [lindex $l 2] }
  }
  return $res
}
proc bigger {m} {
  global db
  if {![regexp {^(.*)_([0-9]+)$} $m -> base sz]} { return "" }
  set best ""
  foreach s {2 3 4 8 12 16 20} { if {$s > $sz && [$db findMaster ${base}_$s] ne "NULL"} { set best ${base}_$s; if {$s >= 4*$sz} { break } } }
  return $best
}
set slew [viol slew]; set cap [viol capacitance]
puts "\[DRVL\] slew nets [dict size $slew], cap nets [dict size $cap]"
set chg [open $out/changes.tcl w]; set ns 0; set nr 0; set nk 0
foreach nn [lsort -unique [concat [dict keys $slew] [dict keys $cap]]] {
  set net [get_nets $nn]
  set drv [get_pins -quiet -of_objects $net -filter "direction==output"]
  if {$drv eq ""} { puts "\[DRVL\] skip $nn: driven by a port"; incr nk; continue }
  set cell [get_cells -of_objects $drv]; set m [get_property $cell ref_name]
  set capv [expr {[dict exists $cap $nn] ? [dict get $cap $nn] : 0}]
  if {$capv > $target && [regexp {__(clk)?(buf|inv)_[0-9]+$} $m]} {
    set n [expr {int(ceil($capv / $target))}]
    puts $chg [list split $nn $n]; incr ns; continue
  }
  if {[dict exists $slew $nn]} {
    set b [bigger $m]
    if {$b ne ""} { puts $chg [list resize [get_full_name $cell] $b]; incr nr; continue }
  }
  puts "\[DRVL\] skip $nn: $m cap $capv"; incr nk
}
close $chg
puts "\[DRVL\] split $ns, resize $nr, skipped $nk"
