set base /foss/shared/grouper_ir_active
read_liberty /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib
read_liberty $base/sram_tt.lib
read_db $base/core.odb
read_sdc $base/core.sdc
set_propagated_clock [all_clocks]
read_spef $base/core.nom.spef
set_pdnsim_net_voltage -net VDD -voltage 3.3
set_pdnsim_net_voltage -net VSS -voltage 0
source $base/model.tcl
set blk [ord::get_db_block]
set macros {}
foreach inst [$blk getInsts] { if {[[$inst getMaster] isBlock]} { lappend macros [$inst getName] } }
foreach m $macros {
  set_power_activity -pins [get_pins $m/CEN] -activity 0 -duty 0
  set_power_activity -pins [get_pins $m/GWEN] -activity 0 -duty 0
  foreach p [get_pins $m/WEN*] { set_power_activity -pins $p -activity 0 -duty 0 }
}
report_power
# vsrc at the finger tips (x 0.5 um, finger centre y)
source $base/fingers.tcl
foreach net {VDD VSS} {
  set f [open /foss/runs/[string tolower $net]_F.loc w]
  foreach r $FINGERS { if {[lindex $r 0] eq $net} {
    puts $f "0.5,[expr [lindex $r 6]/1000.0],4,[expr {$net eq "VDD" ? 3.3 : 0}]" } }
  close $f
}
puts "######## CASE P (finger bpins as sources)"
foreach nn {VDD VSS} {
  if {[catch {analyze_power_grid -net $nn -voltage_file /foss/runs/ir_P_$nn.csv} e]} { puts "FAILED P $nn: $e" } }
puts "######## CASE F (vsrc at finger tips)"
foreach nn {VDD VSS} {
  set l [string tolower $nn]
  if {[catch {analyze_power_grid -net $nn -vsrc /foss/runs/${l}_F.loc -voltage_file /foss/runs/ir_F_$nn.csv} e]} { puts "FAILED F $nn: $e" } }
