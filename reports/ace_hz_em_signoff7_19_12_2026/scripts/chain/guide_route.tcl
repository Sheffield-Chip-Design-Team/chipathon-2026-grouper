# Route net1800 on hand-set guides: its 553 um vertical trunk on Metal4, not Metal2
# (Metal2 trunk on _595_/A2 gives side-area antenna 645 > 400). The guides are
# GRT's own (out/via4fix3) with the trunk moved up; Metal3 guides at both ends.
# Env: G_IN G_OUT ECO_TCL_DIR
source $::env(ECO_TCL_DIR)/eco_common.tcl
read_db $::env(G_IN)
set block [ord::get_db_block]; set top [$block getName]; set tech [ord::get_db_tech]
set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set n [$block findNet net1800]
set w [$n getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
$n clearGuides
set G {
 {Metal1 957600 2553600 974400 2570400} {Metal2 957600 2553600 974400 2570400} {Metal3 957600 2553600 1008000 2570400}
 {Metal2 991200 2553600 1008000 2570400} {Metal1 991200 2553600 1008000 2570400} {Metal1 1008000 2520000 1024800 2536800}
 {Metal2 1008000 1411200 1024800 1428000} {Metal3 1008000 1411200 1058400 1428000} {Metal2 1041600 1411200 1058400 1428000}
 {Metal1 1041600 1411200 1058400 1428000} {Metal3 991200 2553600 1024800 2570400} {Metal2 1008000 2553600 1024800 2570400}
 {Metal1 1008000 2553600 1024800 2570400} {Metal2 1008000 2520000 1024800 2570400} {Metal2 991200 2536800 1008000 2570400}
 {Metal1 991200 2536800 1008000 2553600}
 {Metal4 1008000 1411200 1024800 2536800}
 {Metal3 1008000 2520000 1024800 2536800}
}
foreach g $G { lassign $g l x1 y1 x2 y2; set L [$tech findLayer $l]; odb::dbGuide_create $n $L $L [odb::new_Rect $x1 $y1 $x2 $y2] 0 }
puts "guides on net1800: [llength [$n getGuides]]"
set obs [eco_m2_reroute_obstructions $block {}]
detailed_route -droute_end_iter 32 -or_seed 42 -verbose 1 -output_drc $::env(G_OUT)/$top.drc
foreach o $obs { odb::dbObstruction_destroy $o }
set w [$n getWire]; if {$w eq "NULL"} { puts "ERROR: net1800 not routed"; exit 1 }
puts "post-route antenna check:"
check_antennas -verbose
write_db $::env(G_OUT)/$top.odb; write_def $::env(G_OUT)/$top.def; write_verilog $::env(G_OUT)/$top.nl.v
