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
puts "######## SDC=$sdcfile"
report_clock_properties
report_power
