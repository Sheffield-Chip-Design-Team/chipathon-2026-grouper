read_db /foss/shared/grouper_ir_active/core.odb
set blk [ord::get_db_block]
set dbu [$blk getDbUnitsPerMicron]
set die [$blk getDieArea]
set W [expr double([$die xMax])/$dbu]; set H [expr double([$die yMax])/$dbu]
puts "DIE $W x $H"
foreach nn {VDD VSS} {
  set net [$blk findNet $nn]
  set pinlayers {}
  foreach bt [$net getBTerms] { foreach bp [$bt getBPins] { foreach b [$bp getBoxes] {
    lappend pinlayers [[$b getTechLayer] getName] } } }
  puts "$nn bpin layers: [lsort -unique $pinlayers] count [llength $pinlayers]"
  set cnt 0; set vias 0; set viasW 0
  foreach sw [$net getSWires] { foreach b [$sw getWires] {
    set x0 [expr double([$b xMin])/$dbu]; set y0 [expr double([$b yMin])/$dbu]
    set x1 [expr double([$b xMax])/$dbu]; set y1 [expr double([$b yMax])/$dbu]
    if {[$b isVia]} {
      if {$x1 < 40} { incr viasW }
      continue
    }
    set l [[$b getTechLayer] getName]
    if {$l ne "Metal4" && $l ne "Metal5"} continue
    if {($x1<40 || $x0>$W-40 || $y1<40 || $y0>$H-40) && (($x1-$x0)>1000 || ($y1-$y0)>1000)} {
      puts "RING $nn $l x $x0..$x1 y $y0..$y1"; incr cnt }
  } }
  puts "$nn ring segments: $cnt ; vias in west 40um band: $viasW"
}
