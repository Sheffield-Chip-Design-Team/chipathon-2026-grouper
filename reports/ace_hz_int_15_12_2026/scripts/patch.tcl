read_db ant/final/grouper_soc_chip_core.odb
set block [ord::get_db_block]; set m2 [[[ord::get_db] getTech] findLayer Metal2]
foreach {nm px} {net2767 195400 net2781 1595400} {
  set n [$block findNet $nm]; set w [$n getWire]
  set e [odb::dbWireEncoder]; $e append $w
  $e newPath $m2 ROUTED; $e addPoint $px 3237610; $e addRect -380 -390 380 390; $e end
  puts "patched $nm"
}
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VDD$} -power
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VNW$}
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VSS$} -ground
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VPW$}
global_connect
write_db patch/grouper_soc_chip_core.odb
write_def patch/grouper_soc_chip_core.def
