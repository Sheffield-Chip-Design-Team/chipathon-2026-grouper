set base /foss/shared/grouper_ir_active
read_liberty /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib
read_liberty $base/sram_tt.lib
read_db $base/core.odb
read_sdc $base/core.sdc
set_propagated_clock [all_clocks]
puts "---- power BEFORE spef"
report_power
puts "---- read_spef"
read_spef $base/core.nom.spef
report_parasitic_annotation
puts "---- power AFTER spef"
report_power
