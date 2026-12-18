# IR drop on origin/main's final ODB with the 8 SRAM macros forced active.
set base /foss/shared/grouper_ir_active
set scl /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib
read_liberty $scl
read_liberty $base/sram_tt.lib
read_db $base/core.odb
read_sdc $base/core.sdc
set_propagated_clock [all_clocks]
set_pdnsim_net_voltage -net VDD -voltage 3.3
set_pdnsim_net_voltage -net VSS -voltage 0
puts "== help analyze_power_grid"
help analyze_power_grid

set macros {}
foreach inst [[ord::get_db_block] getInsts] {
  if {[[$inst getMaster] isBlock]} { lappend macros [$inst getName] }
}
puts "MACROS: [llength $macros] $macros"

proc scenario {name macros gwen} {
  # CEN=0 always (enabled); GWEN/WEN static
  foreach m $macros {
    set_power_activity -pins [get_pins $m/CEN] -activity 0 -duty 0
    set_power_activity -pins [get_pins $m/GWEN] -activity 0 -duty $gwen
    foreach p [get_pins $m/WEN*] { set_power_activity -pins $p -activity 0 -duty 0 }
  }
  puts "######## SCENARIO $name"
  report_power
  report_power -instances [lindex $macros 0]
  foreach net {VDD VSS} {
    analyze_power_grid -net $net -voltage_file /foss/runs/ir_${name}_$net.csv
  }
}
scenario write $macros 0
scenario read  $macros 1
