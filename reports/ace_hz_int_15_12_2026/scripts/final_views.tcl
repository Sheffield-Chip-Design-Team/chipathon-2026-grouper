read_db /Users/el1mre/Documents/Grouper/build/wt/eco_int/ant3/final/grouper_soc_chip_core.odb
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VDD$} -power
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VNW$}
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VSS$} -ground
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VPW$}
global_connect
set block [ord::get_db_block]; set u 0
foreach i [$block getInsts] { foreach it [$i getITerms] { set t [[$it getMTerm] getSigType]; if {$t in {POWER GROUND} && [$it getNet] eq "NULL"} { incr u } } }
puts "unconnected power pins: $u"
set D /Users/el1mre/Documents/Grouper/build/wt/eco_int/signoff_in
write_db $D/grouper_soc_chip_core.odb
write_def $D/grouper_soc_chip_core.def
write_verilog $D/grouper_soc_chip_core.nl.v
write_verilog -include_pwr_gnd $D/grouper_soc_chip_core.pnl.v
