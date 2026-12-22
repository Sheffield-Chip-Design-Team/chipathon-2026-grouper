# Fill the same-net Metal2 notch under a north-edge pin: the router jogs into
# the pin at y=3237360 (DBU), leaving 0.18 um between the jog and the pin bottom.
# The patch spans the pin's own x extent from the jog's bottom to the pin's bottom.
read_db $::env(P_IN)
set block [ord::get_db_block]; set tech [[ord::get_db] getTech]
set m2 [$tech findLayer Metal2]
foreach {net pinx jy} $::env(P_NETS) {
  set n [$block findNet $net]; set w [$n getWire]
  set e [odb::dbWireEncoder]
  $e append $w
  $e newPath $m2 ROUTED
  $e addPoint $pinx $jy
  # pin is x +-380, bottom at 3238000; jog wire is +-280 about jy
  $e addRect -380 -280 380 [expr 3238000 - $jy]
  $e end
  puts "patched $net at x=$pinx"
}
write_db $::env(P_OUT)/grouper_soc_chip_core.odb
write_def $::env(P_OUT)/grouper_soc_chip_core.def
