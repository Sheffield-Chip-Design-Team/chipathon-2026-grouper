read_db /Users/el1mre/Documents/Grouper/build/wt/eco_int/signoff_in/grouper_soc_chip_core.odb
set b [ord::get_db_block]
foreach o [$b getObstructions] { odb::dbObstruction_destroy $o }
puts "OBS left [llength [$b getObstructions]]"
write_db /Users/el1mre/Documents/Grouper/build/wt/eco_int/signoff_in/grouper_soc_chip_core.odb
write_def /Users/el1mre/Documents/Grouper/build/wt/eco_int/signoff_in/grouper_soc_chip_core.def
write_verilog /Users/el1mre/Documents/Grouper/build/wt/eco_int/signoff_in/grouper_soc_chip_core.nl.v
write_verilog -include_pwr_gnd /Users/el1mre/Documents/Grouper/build/wt/eco_int/signoff_in/grouper_soc_chip_core.pnl.v
