# apply4 = apply3, but a resize that does not fit in place moves to the nearest gap.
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
array set mov {}
foreach i [$block getInsts] {
  if {![$i isPlaced]} continue
  set b [$i getBBox]; add_occ [$b xMin] [$b xMax] [$b yMin] [$b yMax]
  if {[$i getPlacementStatus] eq "PLACED" && [$b yMax] - [$b yMin] == $rowh && ![[$i getMaster] isBlock]} { set mov([$b yMin],[$b xMin]) $i }
}
foreach o [$block getBlockages] {
  set b [$o getBBox]; add_occ [$b xMin] [$b xMax] [$b yMin] [$b yMax]
}
# Metal2 PDN stripe columns (same list as rip.tcl): std cells there fail DPL's
# blocked-layers check, so treat them as occupied (+0.6 um margin).
foreach {a c} {20.44 25.48 110.60 115.64 200.76 205.80 290.92 295.96 381.08 386.12 471.24 476.28 561.40 566.44 651.56 656.60 741.72 746.76 831.88 836.92 922.04 927.08 1012.20 1017.24 1102.36 1107.40 1192.52 1197.56 1282.68 1287.72 1372.84 1377.88 1463.00 1468.04 1553.16 1558.20} {
  add_occ [expr {int(($a-0.6)*$dbu)}] [expr {int(($c+0.6)*$dbu)}] -1 1000000000
}
# rows split into segments share a y: add_occ then lists a cell once per segment, so dedupe
foreach ry [array names occ] { set occ($ry) [lsort -integer -index 0 [lsort -unique $occ($ry)]] }
proc row_of {y} { global rows; foreach r $rows { if {[lindex $r 0] == $y} { return $r } }; return "" }
proc free_gaps {r} {
  global occ
  lassign $r ry rx0 rx1
  set g {}; set cur $rx0
  foreach iv $occ($ry) { lassign $iv a b; if {$a > $cur} { lappend g [list $cur [expr {min($a,$rx1)}]] }; if {$b > $cur} { set cur $b } }
  if {$cur < $rx1} { lappend g [list $cur $rx1] }
  return $g
}
# Make room for a cell growing by D at [x0,x1) in row ry by sliding movable
# neighbours toward the nearest gap on one side, within SHIFT_UM. Walls (stripes,
# blockages, fixed or multi-row cells) are never moved or crossed.
# Returns the cell's new x0, or "" if neither side has room.
proc shift_fit {ry x0 x1 D} {
  global occ mov dbu
  set lim [expr {int([env_or SHIFT_UM 15] * $dbu)}]
  foreach side {right left} {
    set need $D; set cur [expr {$side eq "right" ? $x1 : $x0}]; set chain {}; set ok 0
    if {$side eq "right"} { set ord [lsort -integer -index 0 $occ($ry)] } else { set ord [lsort -integer -decreasing -index 1 $occ($ry)] }
    foreach it $ord {
      lassign $it a b
      if {$a == $x0 && $b == $x1} continue
      # an interval reaching past the cell's edge (a stripe keep-out) counts, with a negative gap
      if {$side eq "right"} { if {$b <= $x1} continue; set gap [expr {$a - $cur}] } else { if {$a >= $x0} continue; set gap [expr {$cur - $b}] }
      if {$gap >= $need} { set ok 1; break }
      if {![info exists mov($ry,$a)]} break
      set need [expr {$need - $gap}]
      lappend chain [list $a $b $need]
      set cur [expr {$side eq "right" ? $b : $a}]
      if {abs($cur - ($side eq "right" ? $x1 : $x0)) > $lim} break
    }
    if {!$ok} continue
    if {$::shift_dry} { return 0 }
    foreach c [lreverse $chain] {   ;# farthest first, so a cell never lands on one still in place
      lassign $c a b p
      if {![info exists mov($ry,$a)]} { puts "\[G3dbg\] missing mov $ry,$a side $side cell $x0 $x1 D $D chain $chain"; puts "\[G3dbg\] occ [lrange [lsort -integer -index 0 $occ($ry)] 0 end]"; exit 1 }
      set inst $mov($ry,$a); set na [expr {$side eq "right" ? $a + $p : $a - $p}]
      if {[env_or GAP_VERBOSE 0]} { puts "\[G3v\] slide [$inst getName] row $ry $a -> $na (cell at $x0 $x1 need $D)" }
      $inst setLocation $na $ry
      set occ($ry) [lsearch -all -inline -not -exact $occ($ry) [list $a $b]]
      unset mov($ry,$a); set mov($ry,$na) $inst
      lappend occ($ry) [list $na [expr {$b - $a + $na}]]
    }
    set occ($ry) [lsort -integer -index 0 $occ($ry)]
    puts [format "\[G3\] shifted %d cells %s by up to %.2f um" [llength $chain] $side [expr {$D/double($dbu)}]]
    return [expr {$side eq "right" ? $x0 : $x0 - $D}]
  }
  return ""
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

proc find_spot_x {w tx ty xrow rad} {
  global rows
  set best ""; set bd 1e18
  foreach r $rows {
    lassign $r ry rx0 rx1 sw
    if {$ry == $xrow} continue
    set dy [expr {abs($ry - $ty)}]; if {$dy > $rad} continue
    foreach gp [free_gaps $r] {
      lassign $gp a b
      if {$b - $a < $w} continue
      set x [expr {$tx - $w/2}]
      if {$x < $a} { set x $a }; if {$x + $w > $b} { set x [expr {$b - $w}] }
      set x [expr {$rx0 + int(ceil(($x - $rx0) / double($sw))) * $sw}]
      if {$x + $w > $b} { set x [expr {$rx0 + int(floor(($b - $w - $rx0) / double($sw))) * $sw}] }
      if {$x < $a} continue
      set d [expr {abs($x + $w/2 - $tx) + $dy}]
      if {$d < $bd && $d <= $rad} { set bd $d; set best [list $x $r] }
    }
  }
  return $best
}
# A slot of width w for a relocated cell near (tx,ty), not in row xrow: a gap that is wide
# enough, else the nearest smaller gap widened by sliding its row neighbours (shift_fit).
proc find_room {w tx ty xrow rad} {
  global rows
  set c {}
  foreach r $rows {
    lassign $r ry rx0 rx1 sw
    if {$ry == $xrow} continue
    set dy [expr {abs($ry - $ty)}]; if {$dy > $rad} continue
    foreach gp [free_gaps $r] {
      lassign $gp a b
      if {$b <= $a} continue
      set dx [expr {$tx < $a ? $a - $tx : $tx > $b ? $tx - $b : 0}]
      if {$dx + $dy > $rad} continue
      lappend c [list [expr {$dx + $dy}] $a $b $r]
    }
  }
  set c [lsort -integer -index 0 $c]
  foreach e $c {
    lassign $e dd a b r; lassign $r ry rx0 rx1 sw
    if {$b - $a < $w} continue
    set x [expr {$tx - $w/2}]; if {$x < $a} { set x $a }; if {$x + $w > $b} { set x [expr {$b - $w}] }
    set x [expr {$rx0 + int(floor(($x - $rx0) / double($sw))) * $sw}]; if {$x < $a} { set x [expr {$x + $sw}] }
    if {$x + $w <= $b} { return [list $x $r] }
  }
  foreach e [lrange $c 0 79] {
    lassign $e dd a b r; lassign $r ry
    set nx [shift_fit $ry $a $a $w]
    if {$nx ne ""} { return [list $nx $r] }
  }
  return ""
}
set shift_dry 0
array set lowrisk {}
if {[info exists ::env(VICTIMS)]} { set vf [open $::env(VICTIMS)]; foreach vn [split [read $vf] "\n"] { if {$vn ne ""} { set lowrisk($vn) 1 } }; close $vf }
set vreach [expr {int([env_or VICTIM_REACH_UM 30] * $dbu)}]; set vradius [expr {int([env_or VICTIM_RADIUS_UM 40] * $dbu)}]
set nrl 0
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
    # apply4: slide neighbours a few sites to make room in the row
    set nx0 [shift_fit $ry $x0 $x1 [expr {$d - $right - $left > 0 ? $d : $d}]]
    if {$nx0 ne ""} {
      set occ($ry) [lsearch -all -inline -not -exact $occ($ry) [list $x0 $x1]]
      if {[info exists mov($ry,$x0)]} { unset mov($ry,$x0) }
      $i swapMaster $nm; $i setLocation $nx0 $ry
      mark $ry $nx0 [expr {$nx0 + [$nm getWidth]}]
      incr nr; continue
    }
    # apply6: lift one low-risk neighbour (VICTIMS list, from STA) out of this row into the
    # nearest free gap in another row, then slide the rest to make room for the resize.
    if {[array size lowrisk]} {
      set vdone 0; set cands {}
      foreach key [array names mov "$ry,*"] {
        set va [lindex [split $key ,] 1]; if {$va == $x0} continue
        set vi $mov($key); set vn [$vi getName]
        if {![info exists lowrisk($vn)]} continue
        set vb [[$vi getBBox] xMax]
        set dist [expr {$va >= $x1 ? $va - $x1 : $x0 - $vb}]
        if {$dist < 0 || $dist > $vreach} continue
        lappend cands [list $dist $va $vb $vi $vn]
      }
      set nsp 0; set T {}; set feas 0
      foreach c [lrange [lsort -integer -index 0 $cands] 0 15] {
        lassign $c dist va vb vi vn
        set occ($ry) [lsearch -all -inline -not -exact $occ($ry) [list $va $vb]]; unset mov($ry,$va)
        lappend T $c
        set ::shift_dry 1; set t [shift_fit $ry $x0 $x1 $d]; set ::shift_dry 0
        if {$t ne ""} { set feas 1; break }
        if {[llength $T] >= [env_or VICTIM_MAX 4]} break
      }
      if {$feas} {
        set moved {}
        foreach c $T {
          lassign $c dist va vb vi vn; set vw [expr {$vb - $va}]
          set sp [find_room $vw [expr {($va+$vb)/2}] $ry $ry $vradius]
          if {$sp eq ""} { set feas 0; break }
          incr nsp; lappend moved [list $c $sp]
          lassign $sp nx nr_; lassign $nr_ nry
          mark $nry $nx [expr {$nx + $vw}]
        }
        if {$feas} {
          foreach mv $moved {
            lassign $mv c sp; lassign $c dist va vb vi vn; lassign $sp nx nr_; lassign $nr_ nry
            $vi setOrient [lindex $nr_ 5]; $vi setLocation $nx $nry; unset lowrisk($vn)
            puts [format "\[G3\] relocated %s %.2f um for %s" $vn [expr {(abs($nx-$va)+abs($nry-$ry))/double($dbu)}] $a]
          }
          set nx0 [shift_fit $ry $x0 $x1 $d]
          set occ($ry) [lsearch -all -inline -not -exact $occ($ry) [list $x0 $x1]]
          if {[info exists mov($ry,$x0)]} { unset mov($ry,$x0) }
          $i swapMaster $nm; $i setLocation $nx0 $ry
          mark $ry $nx0 [expr {$nx0 + [$nm getWidth]}]
          incr nrl; set vdone 1
        } else {
          # undo the reserved slots; cells slid to open them stay where they are (legal)
          foreach mv $moved { lassign $mv c sp; lassign $c dist va vb vi vn; lassign $sp nx nr_; lassign $nr_ nry
            set occ($nry) [lsearch -all -inline -not -exact $occ($nry) [list $nx [expr {$nx + $vb - $va}]]] }
        }
      }
      if {!$vdone} { foreach c $T { lassign $c dist va vb vi vn; mark $ry $va $vb; set mov($ry,$va) $vi } }
      if {$vdone} { incr nr; continue }
      puts "\[G3\] no relocation for $a: need [expr {$d/double($dbu)}] um, [llength $cands] low-risk neighbours in reach, $nsp with a free spot; tried [llength $T] in segment, room possible: $feas"
    }
    # apply5: with GAP_MOVE off, go on to the buffer fallback (apply4 skipped the change here)
    if {[env_or GAP_MOVE 0]} {
    # move the resized cell to the nearest free gap (within GAP_RADIUS_UM)
    set occ($ry) [lsearch -all -inline -not -exact $occ($ry) [list $x0 $x1]]
    set sp [find_spot [$nm getWidth] [expr {($x0+$x1)/2}] $ry]
    if {$sp ne ""} {
      lassign $sp nx nr_; lassign $nr_ nry
      $i swapMaster $nm; $i setOrient [lindex $nr_ 5]; $i setLocation $nx $nry
      mark $nry $nx [expr {$nx + [$nm getWidth]}]
      puts [format "\[G3\] moved %s %.2f um" $a [expr {(abs($nx-$x0)+abs($nry-$ry))/double($dbu)}]]
      incr nr; continue
    }
    mark $ry $x0 $x1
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
puts "\[G3\] resized in place $nr (of which with a relocated neighbour $nrl), buffers $nb (of which resize fallbacks $nfb), skipped $nsk"
check_placement -verbose
if {[env_or GAP_DRY 0]} {
  set tot 0; set big 0
  foreach r $rows { foreach gp [free_gaps $r] { lassign $gp a b; set tot [expr {$tot+$b-$a}]; if {$b-$a >= [[$db findMaster gf180mcu_fd_sc_mcu7t5v0__buf_4] getWidth]} { incr big } } }
  array set hist {}; array set reg {}
  foreach r $rows { set ry [lindex $r 0]; foreach gp [free_gaps $r] { lassign $gp a b; set w [expr {($b-$a)/double($dbu)}]; if {$w <= 0} continue
    set k [expr {$w < 1.2 ? "a<1.2" : $w < 2.3 ? "b<2.3" : $w < 4.5 ? "c<4.5" : $w < 9 ? "d<9" : $w < 30 ? "e<30" : "f>=30"}]
    if {![info exists hist($k)]} { set hist($k) 0; set hl($k) 0 }; incr hist($k); set hl($k) [expr {$hl($k)+$w}]
    set rk "[expr {int($a/$dbu/405)}],[expr {int($ry/$dbu/405)}]"; if {![info exists reg($rk)]} { set reg($rk) 0 }; set reg($rk) [expr {$reg($rk)+$w}] } }
  foreach k [lsort [array names hist]] { puts "\[G3\] gaps $k um: $hist($k), total [format %.0f $hl($k)] um" }
  foreach k [lsort [array names reg]] { puts "\[G3\] free um in 405-um tile $k: [format %.0f $reg($k)]" }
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
