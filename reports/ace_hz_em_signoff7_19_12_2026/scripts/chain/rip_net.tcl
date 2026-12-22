# Rip one net's routing and reroute it (antenna fix for a net whose diodes
# connect above the violating layer). Env: R_IN R_OUT R_NETS ECO_TCL_DIR
source $::env(ECO_TCL_DIR)/eco_common.tcl
read_db $::env(R_IN)
set block [ord::get_db_block]; set top [$block getName]
set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set_global_routing_layer_adjustment Metal2-Metal5 0.3
# R_M2_ADJ: Metal2 capacity cut for the reroute, so a long net's trunk goes up
# (net1800: a 553 um Metal2 trunk on a gate pin, side-area antenna 645 > 400).
if {[info exists ::env(R_M2_ADJ)]} { set_global_routing_layer_adjustment Metal2 $::env(R_M2_ADJ) }
global_route -start_incremental -allow_congestion
foreach nm $::env(R_NETS) {
  set n [$block findNet $nm]
  set w [$n getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
  $n clearGuides
  # Mark the net dirty for incremental GRT: destroying the wire alone does not,
  # and the net was then left with no guides and no route (LVS open, ace_hz_em_signoff2).
  # Recreate the net: GRT's incremental mode picks up created nets
  # (dbNet create callback); a pin reconnect alone was not enough.
  set its [$n getITerms]; set sig [$n getSigType]
  foreach it $its { $it disconnect }
  odb::dbNet_destroy $n
  set n [odb::dbNet_create $block $nm]; $n setSigType $sig
  foreach it $its { $it connect $n }
  puts "ripped $nm"
}
global_route -end_incremental -allow_congestion
foreach nm $::env(R_NETS) { puts "guides on $nm: [llength [[$block findNet $nm] getGuides]]" }
set obs [eco_m2_reroute_obstructions $block {}]
detailed_route -droute_end_iter 32 -or_seed 42 -verbose 1 -output_drc $::env(R_OUT)/$top.drc
foreach o $obs { odb::dbObstruction_destroy $o }
foreach nm $::env(R_NETS) {
  set w [[$block findNet $nm] getWire]
  if {$w eq "NULL"} { puts "ERROR: $nm has no route after reroute"; exit 1 }
  puts "rerouted $nm: wire length [$w getLength]"
}
puts "post-rip antenna check:"
check_antennas -verbose
write_db $::env(R_OUT)/$top.odb; write_def $::env(R_OUT)/$top.def; write_verilog $::env(R_OUT)/$top.nl.v
