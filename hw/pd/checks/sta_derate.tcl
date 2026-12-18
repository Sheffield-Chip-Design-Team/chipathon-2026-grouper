# Sign-off STA from final/ (ODB + corner libs + written SDC + extracted SPEF) with
# the on-chip-variation derate replaced by DERATE (0 keeps the SDC's own, which
# is the flow's TIME_DERATING_CONSTRAINT, 5%). One derate per process: OpenSTA
# does not always re-time after a second set_timing_derate in the same session.
# Env: REPO PDK_ROOT CORNER (ss_125C_3v00 ...) RC (max|min|nom) DERATE. Run via run_sta_derate.sh.
set R $::env(REPO); set c $::env(CORNER); set rc $::env(RC)
set P $::env(PDK_ROOT)/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
read_db $R/final/odb/grouper_soc_chip_core.odb
read_liberty $P/gf180mcu_fd_sc_mcu7t5v0__$c.lib
read_liberty $R/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__$c.lib
read_sdc $R/final/sdc/grouper_soc_chip_core.sdc
set_propagated_clock [all_clocks]
read_spef $R/final/spef/$rc/grouper_soc_chip_core.$rc.spef
proc ws {} {
  return [format "setup_ws %8.3f setup_tns %9.3f setup_viol %4d  hold_ws %7.3f hold_tns %8.3f hold_viol %4d" \
    [expr [sta::worst_slack_cmd max]*1e9] [expr [sta::total_negative_slack_cmd max]*1e9] [sta::endpoint_violation_count max] \
    [expr [sta::worst_slack_cmd min]*1e9] [expr [sta::total_negative_slack_cmd min]*1e9] [sta::endpoint_violation_count min]]
}
set d $::env(DERATE)
if { $d > 0 } {
  set_timing_derate -early [expr 1.0 - $d]
  set_timing_derate -late  [expr 1.0 + $d]
}
puts "DERATE $c [format %4.0f%% [expr $d*100]] [ws]"
report_checks -path_delay max -digits 3 -format end -group_path_count 200 -endpoint_path_count 1 -slack_max 0 > setup_${c}_$d.rpt
report_checks -path_delay min -digits 3 -format end -group_path_count 200 -endpoint_path_count 1 -slack_max 0 > hold_${c}_$d.rpt
report_checks -path_delay max -digits 3 -fields {slew cap} > setup_path_${c}_$d.rpt
report_checks -path_delay min -digits 3 > hold_path_${c}_$d.rpt
if { $d == 0 } {

check_setup -verbose > check_setup_$c.rpt
report_checks -unconstrained -path_delay max -group_path_count 20 -format end > unconstrained_$c.rpt
}
