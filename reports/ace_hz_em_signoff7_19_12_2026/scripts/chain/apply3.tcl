# Gap-aware DRV ECO: apply drvfix.tcl's change list without moving any existing cell.
#  - resize: only if the wider master fits in the free sites beside the cell
#    (shifting it left if needed); otherwise, for a slew fix, fall back to a buf_8
#    on the cell's output net at the load centroid.
#  - buffer: placed in the nearest free gap in a row (fillers removed) within
#    GAP_RADIUS_UM of the target, row-oriented and site-aligned; skipped if none.
# Nothing is legalised afterwards except a check: every placement is legal by
# construction. Env: ECO_IN_ODB ECO_OUT_DIR ECO_TCL_DIR [ECO_BUF_PREFIX GAP_RADIUS_UM GAP_DRY]
source $::env(ECO_TCL_DIR)/eco_common.tcl
set out $::env(ECO_OUT_DIR)
read_db $::env(ECO_IN_ODB)
set db [ord::get_db]; set block [ord::get_db_block]; set dbu [$block getDbUnitsPerMicron]; set top [$block getName]
set fill_pats [env_or ECO_FILL_CELLS "gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*"]
set radius [expr {int([env_or GAP_RADIUS_UM 60] * $dbu)}]
set pfx [env_or ECO_BUF_PREFIX drv3_buf_]
remove_fillers
if {![env_or GAP_DRY 0]} {
  source $::env(ECO_TCL_DIR)/grt_setup.tcl
  global_route -congestion_iterations 50 -allow_congestion
  global_route -start_incremental -allow_congestion
}

# --- rows and occupancy -------------------------------------------------------
set rows {}
foreach r [$block getRows] {
  lassign [$r getOrigin] rx ry
  set sw [$r getSpacing]; set n [$r getSiteCount]; set sh [[$r getSite] getHeight]
  lappend rows [list $ry $rx [expr {$rx + $n*$sw}] $sw $sh [$r getOrient]]
}
set rows [lsort -integer -index 0 $rows]
set rowh [lindex $rows 0 4]
array set occ {}
foreach r $rows { set occ([lindex $r 0]) {} }
proc add_occ {x0 x1 y0 y1} {
  global occ rows
  foreach r $rows {
    set ry [lindex $r 0]; set rh [lindex $r 4]
    if {$y1 > $ry && $y0 < $ry + $rh} { lappend occ($ry) [list $x0 $x1] }
  }
}
foreach i [$block getInsts] {
  if {![$i isPlaced]} continue
  set b [$i getBBox]; add_occ [$b xMin] [$b xMax] [$b yMin] [$b yMax]
}
foreach o [$block getBlockages] {
  set b [$o getBBox]; add_occ [$b xMin] [$b xMax] [$b yMin] [$b yMax]
}
# Metal2 PDN stripe columns (same list as rip.tcl): std cells there fail DPL's
# blocked-layers check, so treat them as occupied (+0.6 um margin).
foreach {a c} {20.44 25.48 110.60 115.64 200.76 205.80 290.92 295.96 381.08 386.12 471.24 476.28 561.40 566.44 651.56 656.60 741.72 746.76 831.88 836.92 922.04 927.08 1012.20 1017.24 1102.36 1107.40 1192.52 1197.56 1282.68 1287.72 1372.84 1377.88 1463.00 1468.04 1553.16 1558.20} {
  add_occ [expr {int(($a-0.6)*$dbu)}] [expr {int(($c+0.6)*$dbu)}] -1 1000000000
}
foreach ry [array names occ] { set occ($ry) [lsort -integer -index 0 $occ($ry)] }
proc row_of {y} { global rows; foreach r $rows { if {[lindex $r 0] == $y} { return $r } }; return "" }
proc free_gaps {r} {
  global occ
  lassign $r ry rx0 rx1
  set g {}; set cur $rx0
  foreach iv $occ($ry) { lassign $iv a b; if {$a > $cur} { lappend g [list $cur [expr {min($a,$rx1)}]] }; if {$b > $cur} { set cur $b } }
  if {$cur < $rx1} { lappend g [list $cur $rx1] }
  return $g
}
proc mark {ry x0 x1} { global occ; lappend occ($ry) [list $x0 $x1]; set occ($ry) [lsort -integer -index 0 $occ($ry)] }

# nearest free spot of width w to (tx,ty): returns {x row} or ""
proc find_spot {w tx ty} {
  global rows radius
  set best ""; set bd 1e18
  foreach r $rows {
    lassign $r ry rx0 rx1 sw
    set dy [expr {abs($ry - $ty)}]; if {$dy > $radius} continue
    foreach gp [free_gaps $r] {
      lassign $gp a b
      if {$b - $a < $w} continue
      set x [expr {$tx - $w/2}]
      if {$x < $a} { set x $a }; if {$x + $w > $b} { set x [expr {$b - $w}] }
      set x [expr {$rx0 + int(ceil(($x - $rx0) / double($sw))) * $sw}]
      if {$x + $w > $b} { set x [expr {$rx0 + int(floor(($b - $w - $rx0) / double($sw))) * $sw}] }
      if {$x < $a} continue
      set d [expr {abs($x + $w/2 - $tx) + $dy}]
      if {$d < $bd && $d <= $radius + $radius} { set bd $d; set best [list $x $r] }
    }
  }
  return $best
}

proc place_buffer {dnet master tx ty} {
  global block db pfx nb
  set m [$db findMaster $master]; set w [$m getWidth]
  set s [find_spot $w $tx $ty]; if {$s eq ""} { return 0 }
  lassign $s x r; lassign $r ry
  set bi [odb::dbInst_create $block $m "${pfx}$nb"]
  if {$bi eq "NULL"} { puts "cannot create ${pfx}$nb"; exit 1 }
  $bi setOrient [lindex $r 5]; $bi setLocation $x $ry; $bi setPlacementStatus PLACED
  mark $ry $x [expr {$x + $w}]
  set nnet [odb::dbNet_create $block "${pfx}net_$nb"]
  set wr [$dnet getWire]; if {$wr ne "NULL"} { odb::dbWire_destroy $wr }
  foreach itm [$dnet getITerms] { if {[$itm isInputSignal]} { $itm disconnect; $itm connect $nnet } }
  [$bi findITerm I] connect $dnet
  [$bi findITerm Z] connect $nnet
  incr nb
  return 1
}
proc load_centroid {net} {
  set sx 0; set sy 0; set k 0
  foreach it [$net getITerms] { if {![$it isInputSignal]} continue; set b [[$it getInst] getBBox]
    set sx [expr {$sx + ([$b xMin]+[$b xMax])/2}]; set sy [expr {$sy + [$b yMin]}]; incr k }
  if {!$k} { return "" }
  return [list [expr {$sx/$k}] [expr {$sy/$k}]]
}

set nb 0; set nr 0; set nfb 0; set nsk 0
set f [open $out/changes.tcl]
foreach line [split [read $f] "\n"] {
  if {$line eq ""} continue
  lassign $line kind a b
  if {$kind eq "resize"} {
    set i [$block findInst $a]; if {$i eq "NULL"} { puts "missing $a"; exit 1 }
    set nm [$db findMaster $b]
    set bb [$i getBBox]; set x0 [$bb xMin]; set x1 [$bb xMax]; set ry [$bb yMin]
    set r [row_of $ry]; set sw [lindex $r 3]
    set d [expr {[$nm getWidth] - ($x1 - $x0)}]
    # free space either side of the cell in its row
    set left 0; set right 0
    foreach gp [free_gaps $r] { lassign $gp ga gb; if {$gb == $x0} { set left [expr {$gb-$ga}] }; if {$ga == $x1} { set right [expr {$gb-$ga}] } }
    if {$d <= $right + $left} {
      set shift [expr {$d > $right ? $d - $right : 0}]
      set shift [expr {int(ceil($shift / double($sw))) * $sw}]
      if {$shift <= $left} {
        set occ($ry) [lsearch -all -inline -not -exact $occ($ry) [list $x0 $x1]]
        $i swapMaster $nm; $i setLocation [expr {$x0 - $shift}] $ry
        mark $ry [expr {$x0 - $shift}] [expr {$x0 - $shift + [$nm getWidth]}]
        incr nr; continue
      }
    }
    # fallback: buffer the output net at its loads
    set onet ""
    foreach it [$i getITerms] { if {[$it isOutputSignal]} { set onet [$it getNet] } }
    if {$onet ne "" && $onet ne "NULL"} {
      set c [load_centroid $onet]
      if {$c ne "" && [place_buffer $onet [expr {[env_or GAP_SMALL 0] ? "gf180mcu_fd_sc_mcu7t5v0__buf_4" : "gf180mcu_fd_sc_mcu7t5v0__buf_8"}] {*}$c]} { incr nfb; continue }
    }
    puts "\[G3\] skip resize $a"; incr nsk
  } else {
    set dnet [$block findNet $a]
    if {$dnet eq "NULL"} { set dnet [$block findNet [string map {"\[" "\\\[" "\]" "\\\]"} $a]] }
    if {$dnet eq "NULL"} { puts "missing net $a"; exit 1 }
    set bm [expr {[lindex $line 3] ne "" ? [lindex $line 3] : "gf180mcu_fd_sc_mcu7t5v0__buf_8"}]
    if {[env_or GAP_SMALL 0]} { set bm [string map {buf_8 buf_4 buf_4 buf_2} $bm] }
    lassign $b tx ty
    if {[place_buffer $dnet $bm [expr {int($tx*$dbu)}] [expr {int($ty*$dbu)}]]} continue
    puts "\[G3\] skip buffer $a"; incr nsk
  }
}
close $f
puts "\[G3\] resized in place $nr, buffers $nb (of which resize fallbacks $nfb), skipped $nsk"
check_placement -verbose
if {[env_or GAP_DRY 0]} {
  set tot 0; set big 0
  foreach r $rows { foreach gp [free_gaps $r] { lassign $gp a b; set tot [expr {$tot+$b-$a}]; if {$b-$a >= [[$db findMaster gf180mcu_fd_sc_mcu7t5v0__buf_4] getWidth]} { incr big } } }
  puts "\[G3\] free row length outside stripes [expr {$tot/double($dbu)}] um; gaps fitting a buf_4: $big"
  exit 0 }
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
puts "\[G3\] post antenna:"
check_antennas -verbose
write_db $out/$top.odb
write_verilog $out/$top.nl.v
write_verilog -include_pwr_gnd $out/$top.pnl.v
write_def $out/$top.def
