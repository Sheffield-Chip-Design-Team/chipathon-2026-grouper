set run /foss/shared/grouper/signoff_10441_run
set RUN $run/ace_hz_hzfix_signoff
array set ::env {DESIGN_NAME grouper_soc_chip_core CLOCK_PORT clk CLOCK_PERIOD 100 IO_DELAY_CONSTRAINT 20.0
  OUTPUT_CAP_LOAD 72.91 MAX_FANOUT_CONSTRAINT 32 MAX_TRANSITION_CONSTRAINT 3.0 MAX_CAPACITANCE_CONSTRAINT 0.2
  CLOCK_UNCERTAINTY_CONSTRAINT 0.25 CLOCK_TRANSITION_CONSTRAINT 0.15 TIME_DERATING_CONSTRAINT 5.0}
set c max_ss_125C_3v00
define_corners $c
read_liberty -corner $c /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__ss_125C_3v00.lib
if {$::env(WITH_IO) == 1} { read_liberty -corner $c /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_io/lib/gf180mcu_fd_io__ss_125C_2v97.lib.gz }
read_liberty -corner $c /foss/shared/grouper_ir_active/sram_ss.lib
read_verilog $RUN/07-openroad-fillinsertion/grouper_soc_chip_core.nl.v
link_design grouper_soc_chip_core
read_sdc $run/grouper_chip_core.sdc
read_spef -corner $c $RUN/09-openroad-rcx/max/grouper_soc_chip_core.max.spef
puts "VARIANT WITH_IO=$::env(WITH_IO)"
report_power -corner $c
