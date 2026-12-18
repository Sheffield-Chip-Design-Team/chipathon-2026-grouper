source $::env(ECO_TCL_DIR)/eco_common.tcl
set c max_ss_125C_3v00
set out $::env(ECO_OUT_DIR)
eco_load $::env(ECO_IN_ODB) [list $c]
set db [ord::get_db]; set block [ord::get_db_block]; set dbu [$block getDbUnitsPerMicron]
set top [$block getName]
set fill_pats [env_or ECO_FILL_CELLS "gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*"]
remove_fillers
source $::env(ECO_TCL_DIR)/grt_setup.tcl
global_route -congestion_iterations 50 -allow_congestion
global_route -start_incremental -allow_congestion
define_process_corner -ext_model_index 0 $c
extract_parasitics -ext_model_file $::env(ECO_RCX_RULES_$c) -lef_res
write_spef $out/pre.spef
read_spef -corner $c $out/pre.spef
set lim [expr {[env_or ECO_SLEW_LIMIT 3.0] * 0.9}]
proc viol_nets {} {
  global c out
  report_check_types -max_slew -violators -corner $c > $out/v.rpt
  set f [open $out/v.rpt]; set r [read $f]; close $f
  set nets {}
  foreach l [split $r "\n"] {
    if {![string match *VIOLATED* $l]} continue
    set p [get_pins -quiet [lindex $l 0]]
    if {$p eq ""} continue
    foreach n [get_nets -quiet -of_objects $p] { lappend nets [get_full_name $n] }
  }
  return [lsort -unique $nets]
}
proc bigger {m} {
  global db
  if {![regexp {^(.*)_([0-9]+)$} $m -> base sz]} { return "" }
  foreach s {2 3 4 8 12 16 20} {
    if {$s > $sz && [$db findMaster ${base}_$s] ne "NULL"} { return ${base}_$s }
  }
  return ""
}
# clkbuf cells are also used on data nets by the resizer; those have its names.
proc data_cell {name m} {
  if {[string match *icg* $m]} { return 0 }
  if {![string match *clkbuf* $m] && ![string match *clkinv* $m]} { return 1 }
  if {[string match *clkinv* $m]} { return [expr {![regexp {^(clkload|delaybuf)} $name]}] }
  return [regexp {^(wire|max_cap|load_slew|fanout|rebuffer|hold|input|output|split|clone)} $name]
}
# ECO_UPSIZE_SKIP: regexp of cells left alone (no room for larger ones there).
set skip [env_or ECO_UPSIZE_SKIP ""]
set nres 0; set nbuf 0; set buffered {}
set chg [open $out/changes.tcl w]
for {set it 0} {$it < 5} {incr it} {
  set nets [viol_nets]
  puts "\[UP\] iter $it: [llength $nets] slew-violating nets"
  if {![llength $nets]} break
  set did 0
  foreach nn $nets {
    set net [get_nets $nn]
    set drv [get_pins -quiet -of_objects $net -filter "direction==output"]
    if {$drv eq ""} { puts "\[UP\] $nn: no driver pin"; continue }
    set cell [get_cells -of_objects $drv]
    set m [get_property $cell ref_name]
    set cn [get_full_name $cell]
    if {![data_cell $cn $m]} { puts "\[UP\] $nn: clock cell $m, skipped"; continue }
    if {$skip ne "" && [regexp $skip $cn]} { puts "\[UP\] $nn: $cn in a full area, skipped"; continue }
    set b [bigger $m]
    if {$b ne ""} {
      replace_cell $cell $b; incr nres; incr did
      puts $chg [list resize [get_full_name $cell] $b]
      puts "\[UP\] $nn: [get_full_name $cell] $m -> $b"
    } elseif {[lsearch $buffered $nn] < 0} {
      set sx 0; set sy 0; set k 0
      foreach p [get_pins -of_objects $net -filter "direction==input"] {
        set i [$block findInst [get_full_name [get_cells -of_objects $p]]]
        if {$i eq "NULL"} continue
        lassign [$i getLocation] x y; incr sx $x; incr sy $y; incr k
      }
      if {!$k} continue
      set loc [list [expr {$sx/$k/double($dbu)}] [expr {$sy/$k/double($dbu)}]]
      set dnet [sta::sta_to_db_net $net]
      set bm [$db findMaster gf180mcu_fd_sc_mcu7t5v0__buf_8]
      set bi [odb::dbInst_create $block $bm "slew_buf_$nbuf"]
      $bi setLocation [expr {int([lindex $loc 0]*$dbu)}] [expr {int([lindex $loc 1]*$dbu)}]
      $bi setPlacementStatus PLACED
      set nnet [odb::dbNet_create $block "slew_net_$nbuf"]
      set w [$dnet getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
      foreach itm [$dnet getITerms] {
        if {[$itm isInputSignal]} { $itm disconnect; $itm connect $nnet }
      }
      [$bi findITerm I] connect $dnet
      [$bi findITerm Z] connect $nnet
      puts $chg [list buffer [$dnet getName] $loc]
      lappend buffered $nn; incr nbuf; incr did
      puts "\[UP\] $nn: $m is max size, buf_8 at $loc for $k loads"
    }
  }
  if {!$did} break
}
puts "\[UP\] resized $nres, buffered $nbuf"

# ECO_SETUP_TARGET (ns): upsize cells on the worst setup path, on the extracted
# wires, until the worst slack reaches it. Each candidate is tried alone and
# undone; the best few are kept. repair_timing stops on RSZ-0074 when it runs
# again on a layout an ECO wrote (jobs 10739, 10740, 10742).
proc wslack {} { return [worst_slack -max] }
proc path_cells {} {
  set out {}; set seen_q 0
  set pe [lindex [find_timing_paths -path_delay max -sort_by_slack -group_path_count 1 -path_group clk] 0]
  if {$pe eq ""} { return {} }
  foreach pt [get_property $pe points] {
    set pin [get_property $pt pin]
    if {[get_property $pin direction] ne "output"} continue
    set cell [get_cells -quiet -of_objects $pin]
    if {$cell eq ""} continue
    set m [get_property $cell ref_name]
    if {!$seen_q} { if {![string match *dff* $m]} continue; set seen_q 1; continue }
    lappend out $cell
  }
  return $out
}
set target [env_or ECO_SETUP_TARGET ""]
if {$target ne ""} {
  set ns 0
  for {set it 0} {$it < 40} {incr it} {
    set ws [wslack]; set cells [path_cells]
    puts "\[UP\] setup iter $it: worst slack $ws, [llength $cells] cells on the path, $ns upsized"
    if {$ws >= $target} break
    set gains {}
    foreach cell $cells {
      set cn [get_full_name $cell]; set m [get_property $cell ref_name]
      if {![data_cell $cn $m] || ($skip ne "" && [regexp $skip $cn])} continue
      set b [bigger $m]; if {$b eq ""} continue
      replace_cell $cell $b
      set g [expr {[wslack] - $ws}]
      replace_cell $cell $m
      if {$g > 0.01} { lappend gains [list $g $cn $m $b] }
    }
    set k 0
    foreach e [lsort -real -decreasing -index 0 $gains] {
      lassign $e g cn m b
      set cell [get_cells $cn]; set w0 [wslack]
      replace_cell $cell $b
      if {[wslack] <= $w0} { replace_cell $cell $m; continue }
      puts $chg [list resize $cn $b]; incr ns
      puts "\[UP\] setup: $cn $m -> $b, gain $g"
      if {[incr k] >= 6} break
    }
    if {!$k} { puts "\[UP\] setup: nothing on the worst path helps"; break }
  }
  puts "\[UP\] setup upsized $ns, worst slack [wslack]"
}
report_check_types -max_slew -violators -corner $c > $out/after_est.rpt

close $chg
exit 0
