# EM of the supply entry: PDNSim on both nets with the sources only at the west
# supply fingers (Metal4 bpins over each bridge's landing on its ring), so the
# ring, the entry straps and their vias carry the current they will in silicon.
# Optionally rebuilds the PDN first (REBUILD=1) on a placed, unrouted odb with
# PDN_CFG_PROTO, to try PDN changes without a full PnR run.
# Driven by em_psm_run.sh; check the output with em_psm_check.py.
# Env: REPO PDK_ROOT CORNER RC V OUT ODB SDCF [SPEF] PDNENV SCRIPTS_DIR
#      PDN_CFG_PROTO REBUILD CASE(ram|stress) RING_{VDD,VSS}_X{1,2} FINGERS_{VDD,VSS}
source $::env(PDNENV)
set ::env(_TCL_ENV_IN) $::env(PDNENV)
set ::env(PDN_CFG) $::env(PDN_CFG_PROTO)
set R $::env(REPO); set c $::env(CORNER); set rc $::env(RC); set OUT $::env(OUT)
set P $::env(PDK_ROOT)/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
read_db $::env(ODB)
set block [ord::get_db_block]; set tech [ord::get_db_tech]
if {![info exists ::env(REBUILD)] || $::env(REBUILD)} {
  foreach n {VDD VSS} {
    set net [$block findNet $n]
    foreach sw [$net getSWires] { odb::dbSWire_destroy $sw }
    foreach bt [$net getBTerms] { foreach bp [$bt getBPins] { odb::dbBPin_destroy $bp } }
  }
  source $::env(SCRIPTS_DIR)/openroad/common/set_power_nets.tcl
  source $::env(PDN_CFG)
  pdngen
  foreach n {VDD VSS} { catch {check_power_grid -net $n -error_file $OUT/$n-grid.rpt} e; puts "check_power_grid $n: $e" }
  write_db $OUT/proto.odb
}
read_liberty $P/gf180mcu_fd_sc_mcu7t5v0__$c.lib
read_liberty $R/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__$c.lib
read_sdc $::env(SDCF)
set_propagated_clock [all_clocks]
if {[info exists ::env(SPEF)]} { read_spef $::env(SPEF) } else { set_wire_rc -signal -layer Metal2; set_wire_rc -clock -layer Metal3; estimate_parasitics -placement }
report_power > /dev/null
set_power_activity -pins [get_pins u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E] -activity 0 -duty 1
foreach m [get_cells -hier -filter "ref_name==gf180mcu_ocd_ip_sram__sram1024x8m8wm1"] {
  set cen [get_pins -of_objects $m -filter "name==CEN"]; set gw [get_pins -of_objects $m -filter "name==GWEN"]
  if {[regexp {gen_sram\\?\[([0-7])\\?\]} [get_full_name $m] -> k] && $k < 4} { set_power_activity -pins $cen -activity 0.3 -duty 0.25 } else { set_power_activity -pins $cen -activity 0 -duty 1 }
  set_power_activity -pins $gw -activity 0.2 -duty 0.9
}
if {[info exists ::env(CASE)] && $::env(CASE) == "stress"} { set_power_activity -global -activity 0.5; set_power_activity -input -activity 0.5; set_power_activity -pins [get_pins u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E] -activity 0 -duty 1 }
report_power
# Sources: Metal4 bpins over each finger's bridge landing on its ring.
set m4 [$tech findLayer Metal4]
set f [open $OUT/shapes.csv w]
foreach n {VDD VSS} {
  set net [$block findNet $n]
  foreach bt [$net getBTerms] { foreach bp [$bt getBPins] { odb::dbBPin_destroy $bp } }
  set bt [lindex [$net getBTerms] 0]
  set x1 [expr {int($::env(RING_$n\_X1)*2000)}]; set x2 [expr {int($::env(RING_$n\_X2)*2000)}]
  foreach {a b} $::env(FINGERS_$n) {
    set bp [odb::dbBPin_create $bt]
    odb::dbBox_create $bp $m4 $x1 [expr {int($a*2000)}] $x2 [expr {int($b*2000)}]
    $bp setPlacementStatus FIRM
  }
  foreach sw [$net getSWires] { foreach sb [$sw getWires] {
    if {[$sb isVia]} {
      set v [$sb getBlockVia]; if {$v == "NULL"} { set v [$sb getTechVia] }
      set cuts 0; set cl ""
      foreach vb [$v getBoxes] { set l [$vb getTechLayer]; if {[$l getType] == "CUT"} { incr cuts; set cl [$l getName] } }
      puts $f "$n,via,$cl,[$sb xMin],[$sb yMin],[$sb xMax],[$sb yMax],$cuts"
    } else {
      puts $f "$n,wire,[[$sb getTechLayer] getName],[$sb xMin],[$sb yMin],[$sb xMax],[$sb yMax],0"
    }
  } }
}
close $f
set_pdnsim_net_voltage -net VDD -voltage $::env(V)
set_pdnsim_net_voltage -net VSS -voltage 0
foreach n {VDD VSS} {
  analyze_power_grid -net $n -source_type FULL -enable_em -em_outfile $OUT/em_$n.rpt -voltage_file $OUT/v_$n.rpt
}
