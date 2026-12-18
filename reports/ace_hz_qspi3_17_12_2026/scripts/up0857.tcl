# Antenna fix for net731 (side-area ratio 586 > 400 on Metal3 at a buf_1 sink):
# make the sink a buf_2 (gate 0.4985 -> 1.102 um^2). In place it would put its
# pin under the x=381.08 Metal2 stripe (DPL-0010), so move it to the nearest
# filler run, within 4 rows, that fits a buf_2 clear of every stripe column
# (+0.6 um). Only fillers are removed; no other cell moves.
read_db $::env(IN)
set b [ord::get_db_block]; set db [ord::get_db]; set dbu [$b getDbUnitsPerMicron]
set i [$b findInst {u_grouper_soc_top.u_grouper_soc_dig_ss.u_periph_ss.u_interconnect._0857_}]
set m2 [$db findMaster gf180mcu_fd_sc_mcu7t5v0__buf_2]
set w [$m2 getWidth]; set h [$m2 getHeight]
lassign [$i getLocation] x0 y0
set stripes {20.44 25.48 110.60 115.64 200.76 205.80 290.92 295.96 381.08 386.12 471.24 476.28 561.40 566.44 651.56 656.60 741.72 746.76 831.88 836.92 922.04 927.08 1012.20 1017.24 1102.36 1107.40 1192.52 1197.56 1282.68 1287.72 1372.84 1377.88 1463.00 1468.04 1553.16 1558.20}
proc clear {xa xb} { global stripes dbu; foreach {a c} $stripes { if {$xb > ($a-0.6)*$dbu && $xa < ($c+0.6)*$dbu} { return 0 } }; return 1 }
# filler cells by row y, plus the instance itself (its own space is free once it moves)
set best ""; set bd 1e18
set fill {}
foreach j [$b getInsts] {
  set mn [[$j getMaster] getName]
  if {$j ne $i && ![string match *fill* $mn]} continue
  lassign [$j getLocation] jx jy
  if {abs($jy - $y0) > 4*$h} continue
  lappend fill [list $jy $jx [expr {$jx + [[$j getMaster] getWidth]}] [$j getName] [$j getOrient]]
}
set fill [lsort -integer -index 0 [lsort -integer -index 1 $fill]]
# merge abutting free cells into runs per row
set runs {}; set cur ""
foreach f $fill { lassign $f fy fa fb nm or
  if {$cur ne "" && [lindex $cur 0] == $fy && [lindex $cur 2] == $fa} { lset cur 2 $fb; lset cur 3 [concat [lindex $cur 3] $nm] } else { if {$cur ne ""} { lappend runs $cur }; set cur [list $fy $fa $fb [list $nm] $or] } }
lappend runs $cur
set site [[[lindex [$b getRows] 0] getSite] getWidth]
foreach r $runs { lassign $r ry ra rb nms or
  for {set x $ra} {$x + $w <= $rb} {incr x $site} {
    if {![clear $x [expr {$x+$w}]]} continue
    set d [expr {abs($x - $x0) + abs($ry - $y0)}]
    if {$d < $bd} { set bd $d; set best [list $ry $x $nms $or] } } }
if {$best eq ""} { puts "FATAL no gap"; exit 1 }
lassign $best ry bx nms or
puts [format "move to x %.2f y %.2f (%.1f um away) orient %s" [expr {$bx/double($dbu)}] [expr {$ry/double($dbu)}] [expr {$bd/double($dbu)}] $or]
foreach nm $nms { set j [$b findInst $nm]; if {$j ne $i && $j ne "NULL"} { set c [$j getBBox]; if {[$c xMax] > $bx && [$c xMin] < $bx + $w} { puts "rm $nm"; odb::dbInst_destroy $j } } }
$i setPlacementStatus PLACED
$i swapMaster $m2
$i setOrient $or
$i setLocation $bx $ry
$i setPlacementStatus FIXED
filler_placement {gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*}
check_placement -verbose
set o [open $::env(OUT)/nets.drc w]
foreach it [$i getITerms] { set n [$it getNet]; if {$n ne "NULL" && [$n getSigType] ni {POWER GROUND}} { puts $o "violation type: x  net:[$n getName]" } }
close $o
write_db $::env(OUT)/in.odb
