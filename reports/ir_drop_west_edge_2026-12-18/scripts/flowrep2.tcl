# Replicate OpenROAD.STAPostPNR (sta -no_splash) for max_ss: netlist + config SDC + SPEF.
set run /foss/shared/grouper/signoff_10441_run
set RUN $run/ace_hz_hzfix_signoff
array set ::env {DESIGN_NAME grouper_soc_chip_core CLOCK_PORT clk CLOCK_PERIOD 100 IO_DELAY_CONSTRAINT 20.0
  OUTPUT_CAP_LOAD 72.91 MAX_FANOUT_CONSTRAINT 32 MAX_TRANSITION_CONSTRAINT 3.0 MAX_CAPACITANCE_CONSTRAINT 0.2
  CLOCK_UNCERTAINTY_CONSTRAINT 0.25 CLOCK_TRANSITION_CONSTRAINT 0.15 TIME_DERATING_CONSTRAINT 5.0}
set sdcfile $::env(SDCFILE)
read_liberty /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__ss_125C_3v00.lib
read_liberty /foss/shared/grouper_ir_active/sram_ss.lib
read_verilog $RUN/07-openroad-fillinsertion/grouper_soc_chip_core.nl.v
link_design grouper_soc_chip_core
read_sdc $sdcfile
read_spef $RUN/09-openroad-rcx/max/grouper_soc_chip_core.max.spef

proc pw {tag} { puts "POWER_TAG $tag"; report_power }
pw "0_baseline"
report_checks -sort_by_slack -path_delay min -fields {slew cap input net fanout} -format full_clock_expanded -group_path_count 1000 > /dev/null
pw "1_after_min_checks"
report_checks -sort_by_slack -path_delay max -fields {slew cap input net fanout} -format full_clock_expanded -group_path_count 1000 > /dev/null
pw "2_after_max_checks"
report_checks -unconstrained -fields {slew cap input net fanout} -format full_clock_expanded > /dev/null
report_check_types -max_slew -max_capacitance -max_fanout -violators > /dev/null
report_parasitic_annotation -report_unannotated > /dev/null
pw "3_after_unconstrained_slewcap_annotation"
check_setup -verbose -unconstrained_endpoints -multiple_clock -no_clock -no_input_delay -loops -generated_clocks > /dev/null
pw "4_after_check_setup"
