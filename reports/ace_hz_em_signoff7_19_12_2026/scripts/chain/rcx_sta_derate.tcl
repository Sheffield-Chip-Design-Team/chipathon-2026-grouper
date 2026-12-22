# RCX extraction + STA for one corner, the way the flow signs off
# (OpenROAD.RCX then OpenROAD.STAPostPNR, one corner per process).
#
#   ECO_IN_ODB    routed design
#   ECO_CORNER    corner name; its RCX rules come from ECO_RCX_RULES_<corner>
#   ECO_OUT_DIR   SPEF and reports go here
#   ECO_TCL_DIR, ECO_SDC, ECO_LIBS_<corner> (eco_common.tcl)

source $::env(ECO_TCL_DIR)/eco_common.tcl

set corner  $::env(ECO_CORNER)
set out_dir $::env(ECO_OUT_DIR)
set probe_pins [env_or ECO_PROBE_PINS "u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E"]
file mkdir $out_dir

eco_load $::env(ECO_IN_ODB) [list $corner]
if { [info exists ::env(ECO_DERATE)] && $::env(ECO_DERATE) ne "" } {
    set d [expr {double($::env(ECO_DERATE)) / 100.0}]
    set_timing_derate -early [expr {1.0 - $d}]
    set_timing_derate -late  [expr {1.0 + $d}]
    puts "\[ECO\] timing derate early [expr {1.0 - $d}] late [expr {1.0 + $d}]"
}
set top [[ord::get_db_block] getName]

# RCX_MERGE_VIA_WIRE_RES is true in the flow, so no -no_merge_via_res.
define_process_corner -ext_model_index 0 $corner
extract_parasitics -ext_model_file $::env(ECO_RCX_RULES_$corner) -lef_res
set spef $out_dir/$top.$corner.spef
write_spef $spef
read_spef -corner $corner $spef

eco_snapshot rcx [list $corner]
foreach p $probe_pins {
    if { [catch { report_slews [get_pins $p] } e] } { puts "\[ECO\] report_slews $p: $e" }
}
report_check_types -max_slew -max_capacitance -violators -corner $corner > $out_dir/drv.$corner.rpt
report_checks -path_delay max -group_path_count 1 -fields {slew cap fanout} -digits 3 > $out_dir/max.$corner.rpt
report_checks -path_delay min -group_path_count 1 -digits 3 > $out_dir/min.$corner.rpt
