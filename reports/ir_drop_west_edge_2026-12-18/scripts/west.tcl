set base /foss/shared/grouper_ir_active
read_liberty /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib
read_liberty $base/sram_tt.lib
read_db $base/core.odb
read_sdc $base/core.sdc
set_propagated_clock [all_clocks]
set_pdnsim_net_voltage -net VDD -voltage 3.3
set_pdnsim_net_voltage -net VSS -voltage 0
set blk [ord::get_db_block]; set dbu [$blk getDbUnitsPerMicron]
# Metal5 horizontal straps near the west edge (y<260), both nets
foreach nn {VDD VSS} { foreach sw [[$blk findNet $nn] getSWires] { foreach b [$sw getWires] {
  if {[$b isVia]} continue
  if {[[$b getTechLayer] getName] ne "Metal5"} continue
  set y0 [expr double([$b yMin])/$dbu]; set y1 [expr double([$b yMax])/$dbu]
  if {$y0 < 260 && ([$b xMax]-[$b xMin])/$dbu > 1000} { puts "M5STRAP $nn y $y0..$y1" } } } }
foreach m [list] {}
set macros {}
foreach inst [$blk getInsts] { if {[[$inst getMaster] isBlock]} { lappend macros [$inst getName] } }
foreach m $macros {
  set_power_activity -pins [get_pins $m/CEN] -activity 0 -duty 0
  set_power_activity -pins [get_pins $m/GWEN] -activity 0 -duty 0
  foreach p [get_pins $m/WEN*] { set_power_activity -pins $p -activity 0 -duty 0 }
}
proc mk {file pts v} { set f [open $file w]; foreach p $pts { puts $f "[lindex $p 0],[lindex $p 1],4,$v" }; close $f }
# Case A: on the west Metal4 ring, at the finger rows
mk /foss/runs/vdd_A.loc {{10.6 120} {10.6 140} {10.6 160} {10.6 180}} 3.3
mk /foss/runs/vss_A.loc {{3.6 20} {3.6 40} {3.6 60} {3.6 80}} 0
# Case B: single point at the south-west ring corner (worst plausible single entry)
mk /foss/runs/vdd_B.loc {{10.6 11.2}} 3.3
mk /foss/runs/vss_B.loc {{3.6 4.2}} 0
foreach c {A B} {
  puts "######## CASE $c"
  foreach nn {VDD VSS} {
    set l [string tolower $nn]
    if {[catch {analyze_power_grid -net $nn -vsrc /foss/runs/${l}_$c.loc -voltage_file /foss/runs/ir_${c}_$nn.csv} err]} { puts "FAILED $c $nn: $err" }
  }
}
