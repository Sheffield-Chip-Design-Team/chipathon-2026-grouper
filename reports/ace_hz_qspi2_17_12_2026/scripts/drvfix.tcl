# Build a change list for apply2.tcl from sign-off parasitics (max_ss):
#  slew-violating data nets: upsize the driver, else buf_8 at the load centroid;
#  cap-violating data nets: buf_4 halfway between driver and load centroid.
# Clock nets (clkbuf / icg drivers) are left to CTS. Env: ECO_IN_ODB ECO_OUT_DIR DRV_SPEF
source $::env(ECO_TCL_DIR)/eco_common.tcl
set c max_ss_125C_3v00
set out $::env(ECO_OUT_DIR); file mkdir $out
eco_load $::env(ECO_IN_ODB) [list $c]
read_spef -corner $c $::env(DRV_SPEF)
set db [ord::get_db]; set block [ord::get_db_block]; set dbu [$block getDbUnitsPerMicron]
proc viol {kind} {
  global c out
  report_check_types -max_$kind -violators -corner $c > $out/$kind.rpt
  set f [open $out/$kind.rpt]; set r [read $f]; close $f
  set nets {}
  foreach l [split $r "\n"] {
    if {![string match *VIOLATED* $l]} continue
    set p [get_pins -quiet [lindex $l 0]]; if {$p eq ""} continue
    foreach n [get_nets -quiet -of_objects $p] { lappend nets [get_full_name $n] }
  }
  return [lsort -unique $nets]
}
proc bigger {m} {
  global db
  if {![regexp {^(.*)_([0-9]+)$} $m -> base sz]} { return "" }
  foreach s {2 3 4 8 12 16 20} { if {$s > $sz && [$db findMaster ${base}_$s] ne "NULL"} { return ${base}_$s } }
  return ""
}
proc xy {inst} { global block dbu; set i [$block findInst $inst]; if {$i eq "NULL"} {return ""}; lassign [$i getLocation] x y; return [list [expr {$x/double($dbu)}] [expr {$y/double($dbu)}]] }
set slew [viol slew]; set cap [viol capacitance]
puts "\[DRV\] slew nets [llength $slew], cap nets [llength $cap]"
set chg [open $out/changes.tcl w]; set nres 0; set nbuf 0; set nskip 0; set done {}
foreach {kind nets} [list slew $slew cap $cap] {
  foreach nn $nets {
    if {$nn in $done} continue
    set net [get_nets $nn]
    set drv [get_pins -quiet -of_objects $net -filter "direction==output"]
    if {$drv eq ""} { puts "\[SKIP\] nodrv $nn"; incr nskip; continue }
    set cell [get_cells -of_objects $drv]; set m [get_property $cell ref_name]
    set iname [get_full_name $cell]
    if {[string match clkbuf_* $iname] || [string match clkload* $iname] || [string match *icg* $m]} { puts "\[SKIP\] clock $nn $m $iname"; incr nskip; continue }
    set loads [get_pins -of_objects $net -filter "direction==input"]
    set sx 0; set sy 0; set k 0
    foreach p $loads { set l [xy [get_full_name [get_cells -of_objects $p]]]; if {$l eq ""} continue; set sx [expr {$sx+[lindex $l 0]}]; set sy [expr {$sy+[lindex $l 1]}]; incr k }
    if {!$k} { puts "\[SKIP\] noloadxy $nn"; incr nskip; continue }
    set cx [expr {$sx/$k}]; set cy [expr {$sy/$k}]
    if {$kind eq "slew"} {
      set b [bigger $m]
      if {$b ne ""} { puts $chg [list resize [get_full_name $cell] $b]; incr nres; lappend done $nn; continue }
      puts $chg [list buffer $nn [list $cx $cy] gf180mcu_fd_sc_mcu7t5v0__buf_8]
    } else {
      set d [xy [get_full_name $cell]]
      puts $chg [list buffer $nn [list [expr {([lindex $d 0]+$cx)/2}] [expr {([lindex $d 1]+$cy)/2}]] gf180mcu_fd_sc_mcu7t5v0__buf_4]
    }
    incr nbuf; lappend done $nn
  }
}
close $chg
puts "\[DRV\] resize $nres, buffer $nbuf, skipped (clock / no driver) $nskip"
