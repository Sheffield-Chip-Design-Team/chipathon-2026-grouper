# Apply eco/ace_pdn_west.tcl's supply-pin refit (template fingers only) to a routed odb. Env: P_IN P_OUT G
source $::env(G)/librelane/classic/eco/ace_pdn_west.tcl
read_db $::env(P_IN)
ace_pdn_west::refit_pins [ord::get_db_block]
write_db $::env(P_OUT)/grouper_soc_chip_core.odb; write_def $::env(P_OUT)/grouper_soc_chip_core.def; write_verilog $::env(P_OUT)/grouper_soc_chip_core.nl.v
