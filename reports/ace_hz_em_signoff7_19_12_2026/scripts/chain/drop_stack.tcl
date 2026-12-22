# Remove the channel-strap via stacks centred near (X, Y) um. Env: D_IN D_OUT X Y NET
read_db $::env(D_IN)
set b [ord::get_db_block]; set n 0
foreach sw [[$b findNet $::env(NET)] getSWires] { foreach sb [$sw getWires] {
  if {![$sb isVia]} continue
  set v [$sb getBlockVia]; if {$v eq "NULL" || ![string match ch_via* [$v getName]]} continue
  lassign [$sb getViaXY] x y
  if {abs($x/2000.0 - $::env(X)) < 0.5 && abs($y/2000.0 - $::env(Y)) < 0.5} { puts "drop [$v getName] at [expr {$x/2000.0}],[expr {$y/2000.0}]"; odb::dbSBox_destroy $sb; incr n }
} }
puts "dropped $n"
write_db $::env(D_OUT)/grouper_soc_chip_core.odb; write_def $::env(D_OUT)/grouper_soc_chip_core.def; write_verilog $::env(D_OUT)/grouper_soc_chip_core.nl.v
