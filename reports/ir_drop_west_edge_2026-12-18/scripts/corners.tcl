set base /foss/shared/grouper_ir_active
set L /foss/pdks/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__
define_corners nom_tt min_ff max_ss
read_liberty -corner nom_tt ${L}tt_025C_3v30.lib
read_liberty -corner nom_tt $base/sram_tt.lib
read_liberty -corner min_ff ${L}ff_n40C_3v60.lib
read_liberty -corner min_ff $base/sram_ff.lib
read_liberty -corner max_ss ${L}ss_125C_3v00.lib
read_liberty -corner max_ss $base/sram_ss.lib
read_db $base/core.odb
read_sdc $base/core.sdc
set_propagated_clock [all_clocks]
foreach c {nom_tt min_ff max_ss} {
  puts "######## CORNER $c"
  report_power -corner $c
}
