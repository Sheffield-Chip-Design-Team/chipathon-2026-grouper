read_db $::env(CHECK_ODB)
set ::env(DIODE_CELL) gf180mcu_fd_sc_mcu7t5v0__antenna/I
source /foss/designs/diode_pdn_guard.tcl
diode_pdn::require_reserved
diode_pdn::check eco_candidate
