# report_power on final/ (default activity, then every net 0.5/cycle). Env: REPO PDK_ROOT CORNER RC
set R $::env(REPO); set c $::env(CORNER); set rc $::env(RC)
set P $::env(PDK_ROOT)/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
read_db $R/final/odb/grouper_soc_chip_core.odb
read_liberty $P/gf180mcu_fd_sc_mcu7t5v0__$c.lib
read_liberty $R/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__$c.lib
read_sdc $R/final/sdc/grouper_soc_chip_core.sdc
set_propagated_clock [all_clocks]
read_spef $R/final/spef/$rc/grouper_soc_chip_core.$rc.spef
puts "== default activity"; report_power
set_power_activity -global -activity 0.5
set_power_activity -input -activity 0.5
puts "== every net toggling at 0.5 per cycle"; report_power
