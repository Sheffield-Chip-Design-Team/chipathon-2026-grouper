source [file dirname [info script]]/sta.tcl
report_worst_slack -max
foreach c [get_cells -hier *u_sram_macro] {
  set p [get_pins -of_objects $c -filter "direction==input"]
  foreach q $p { if {[string match */CLK [get_full_name $q]]} { puts "SRAMCLK [get_full_name $c] [get_property $q arrival_min_rise] [get_property $q arrival_max_rise]" } }
}
