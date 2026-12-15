# Print every vertical Metal2 PDN stripe of a run as ROUTING_OBSTRUCTIONS
# entries, in microns, for pasting into a config (#46):
#
#   ODB=runs/<tag>/NN-openroad-generatepdn/grouper_soc_chip_core.odb \
#     openroad -exit -no_splash scripts/list_m2_straps.tcl
#
# Detailed routing honours these stripes, but a late reroute (antenna diodes
# inserted after routing, or an ECO) can short a signal into one. A hard
# Metal2 blockage over each stripe keeps signals off them for good.
read_db $::env(ODB)
set blk [ord::get_db_block]
set dbu [[[ord::get_db] getTech] getDbUnitsPerMicron]
set rows {}
foreach n {VDD VSS} {
  foreach sw [[$blk findNet $n] getSWires] {
    foreach b [$sw getWires] {
      if {[$b isVia] || [[$b getTechLayer] getName] ne "Metal2"} continue
      # vertical stripes only
      if {[$b yMax] - [$b yMin] <= [$b xMax] - [$b xMin]} continue
      lappend rows [list [expr {[$b xMin] / double($dbu)}] [expr {[$b yMin] / double($dbu)}] \
                         [expr {[$b xMax] / double($dbu)}] [expr {[$b yMax] / double($dbu)}] $n]
    }
  }
}
foreach r [lsort -real -index 0 [lsort -real -index 1 [lsort -unique $rows]]] {
  lassign $r x0 y0 x1 y1 n
  puts [format {  - ["Metal2", %.2f, %.2f, %.2f, %.2f]   # %s} $x0 $y0 $x1 $y1 $n]
}
