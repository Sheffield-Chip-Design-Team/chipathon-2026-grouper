# Add the 12 west-edge Metal2 fingers + Metal2->Metal4 via stacks (geometry of
# build_ace_pdn_bridges.py) to the in-memory ODB.   units of FINGERS: nm.
source /foss/shared/grouper_ir_active/fingers.tcl
set blk [ord::get_db_block]; set tech [ord::get_db_tech]
set dbu [$blk getDbUnitsPerMicron]
proc u {nm} { upvar dbu dbu; return [expr {int(round($nm*$dbu/1000.0))}] }
set m2 [$tech findLayer Metal2]; set v2 [$tech findLayer Via2]; set m3 [$tech findLayer Metal3]
set v3 [$tech findLayer Via3]; set m4 [$tech findLayer Metal4]
set CH 130; set CP 620; set k 0
foreach net {VDD VSS} {
  set n [$blk findNet $net]
  set sw [odb::dbSWire_create $n ROUTED]
  # drop the pre-existing edge pins so they cannot act as sources
  foreach bt [$n getBTerms] { odb::dbBTerm_destroy $bt }
  foreach f $FINGERS {
    lassign $f nn y1 y2 rx1 rx2 cx cy cols rws ox oy
    if {$nn ne $net} continue
    incr k
    odb::dbSBox_create $sw $m2 [u 0] [u $y1] [u $rx2] [u $y2] STRIPE
    foreach {tag lo cut hi} [list a $m2 $v2 $m3  b $m3 $v3 $m4] {
      set via [odb::dbVia_create $blk "fing${k}_$tag"]
      odb::dbBox_create $via $lo [u -$ox] [u -$oy] [u $ox] [u $oy]
      odb::dbBox_create $via $hi [u -$ox] [u -$oy] [u $ox] [u $oy]
      for {set c 0} {$c < $cols} {incr c} { for {set r 0} {$r < $rws} {incr r} {
        set x [expr {(2*$c-$cols+1)*$CP/2}]; set y [expr {(2*$r-$rws+1)*$CP/2}]
        odb::dbBox_create $via $cut [u [expr $x-$CH]] [u [expr $y-$CH]] [u [expr $x+$CH]] [u [expr $y+$CH]] }}
      odb::dbSBox_create $sw $via [u $cx] [u $cy] STRIPE
    }
    # finger pin at the die edge, x 0..1 um
    set bt [odb::dbBTerm_create $n "${net}_fing$k"]
    $bt setSigType POWER
    set bp [odb::dbBPin_create $bt]
    odb::dbBox_create $bp $m2 [u 0] [u $y1] [u 1000] [u $y2]
    $bp setPlacementStatus FIRM
  }
}
puts "FINGER MODEL: $k fingers added"
