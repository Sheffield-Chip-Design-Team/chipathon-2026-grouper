set base /foss/shared/grouper_ir_active
read_liberty /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib
read_liberty $base/sram_tt.lib
read_db $base/core.odb
set_cmd_units -time ns -capacitance pF -current mA -voltage V -resistance kOhm -distance um
puts "---- units (flow style)"
report_units
read_sdc $base/core.sdc
set_propagated_clock [all_clocks]
report_clock_properties
report_power
