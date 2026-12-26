# Extra Metal2 power straps in the channel between the two SRAM rows.
#
# The core grid ties each net's Metal1 rails up every 180 um (Metal2 straps with
# Via1 at every rail, Via2 to the Metal3 strap across the channel). In the
# channel, where CTS put its clkbuf_16 clusters, one 180 um rail span then
# carries all its cells' current: on ace_hz_em_signoff4 a VDD rail at
# (387, 576) read 1.15x (ram) / 1.00x (stress) of the Metal1 EM limit.
# This copies an existing strap of each net (Metal2 stripe, its Via1 arrays and
# its Via2 to the Metal3 strap) into the middle of every same-net gap, 4 um right
# of the other net's strap, so each rail is tied every 90 um. Signal nets that
# collide with the new metal are ripped and rerouted.
#
# Env: C_IN C_OUT ECO_TCL_DIR [C_ONLY="VDD:480.28 ..."] [C_NETS=file of net names] [C_GAP_UM=4.0] [C_DRY=0]
# Run once with C_DRY=1 (writes C_OUT/new_straps.txt), then channel_hits.py, then again.
source $::env(ECO_TCL_DIR)/eco_common.tcl
read_db $::env(C_IN)
set block [ord::get_db_block]; set top [$block getName]; set tech [ord::get_db_tech]
set u 2000; proc um {v} { return [expr {int(round($v * 2000))}] }
set gap [expr {[info exists ::env(C_GAP_UM)] ? $::env(C_GAP_UM) : 4.0}]
set m2 [$tech findLayer Metal2]
# channel straps: Metal2 stripes that end inside the die (the full-height ones are the outer straps)
proc channel_straps {block net} {
    set out {}
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {[$sb isVia] || [[$sb getTechLayer] getName] ne "Metal2"} continue
        if {[$sb yMin] > [um 500] && [$sb yMax] < [um 800]} { lappend out $sb }
    } }
    return [lsort -command {apply {{a b} {expr {[$a xMin] - [$b xMin]}}}} $out]
}
proc all_straps {block net} {
    set out {}
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {[$sb isVia] || [[$sb getTechLayer] getName] ne "Metal2"} continue
        if {[$sb yMin] < [um 560] && [$sb yMax] > [um 720] && [$sb getDY] > [$sb getDX]} { lappend out $sb }
    } }
    return [lsort -command {apply {{a b} {expr {[$a xMin] - [$b xMin]}}}} $out]
}
set S(VDD) [channel_straps $block VDD]; set S(VSS) [channel_straps $block VSS]
set A(VDD) [all_straps $block VDD]; set A(VSS) [all_straps $block VSS]
puts "channel straps: VDD [llength $S(VDD)], VSS [llength $S(VSS)]; spanning the channel: VDD [llength $A(VDD)], VSS [llength $A(VSS)]"
# the Metal3 strap of each net across the channel (Via2 landing)
proc m3_strap {block net} {
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {![$sb isVia] && [[$sb getTechLayer] getName] eq "Metal3" && [$sb yMin] > [um 500] && [$sb yMax] < [um 800]} { return $sb }
    } }
    return NULL
}
set new {}
foreach {net other} {VDD VSS VSS VDD} {
    set tpl [lindex $S($net) [expr {[llength $S($net)] / 2}]]
    set m3 [m3_strap $block $net]
    set tw [expr {[$tpl xMax] - [$tpl xMin]}]
    # template's vias: everything of this net whose centre lies on the template stripe
    set tv {}
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {![$sb isVia]} continue
        lassign [$sb getViaXY] vx vy
        if {$vx >= [$tpl xMin] && $vx <= [$tpl xMax] && $vy >= [$tpl yMin] && $vy <= [$tpl yMax]} {
            set v [$sb getBlockVia]
            if {$v eq "NULL"} continue
            set cl [[[$v getViaParams] getCutLayer] getName]
            if {$cl ne "Via1" && $cl ne "Via2"} continue
            lappend tv [list $v [expr {$vx - [$tpl xMin]}] $vy [$sb getWireShapeType]]
        }
    } }
    set sw [lindex [[$block findNet $net] getSWires] 0]
    foreach o $A($other) {
        set x1 [expr {[$o xMax] + [um $gap]}]; set x2 [expr {$x1 + $tw}]
        # only between two straps of this net, and where this net's Metal3 strap is above
        set l 0; set r 0
        foreach s $A($net) { if {[$s xMax] < $x1} { set l 1 }; if {[$s xMin] > $x2} { set r 1 } }
        if {!$l || !$r || $x1 < [$m3 xMin] || $x2 > [$m3 xMax]} continue
        # C_ONLY: "NET:x1_um ..." limits the ECO to the listed gaps
        if {[info exists ::env(C_ONLY)] && [lsearch -exact $::env(C_ONLY) [format "%s:%.2f" $net [expr {$x1/2000.0}]]] < 0} continue
        odb::dbSBox_create $sw $m2 $x1 [$tpl yMin] $x2 [$tpl yMax] STRIPE
        set nv 0
        foreach t $tv { lassign $t v dx vy st; odb::dbSBox_create $sw $v [expr {$x1 + $dx}] $vy $st; incr nv }
        lappend new [list $net $x1 [$tpl yMin] $x2 [$tpl yMax]]
        puts [format "new %s strap x %.2f-%.2f y %.2f-%.2f, %d vias" $net [expr {$x1/2000.0}] [expr {$x2/2000.0}] [expr {[$tpl yMin]/2000.0}] [expr {[$tpl yMax]/2000.0}] $nv]
    }
}
set f [open $::env(C_OUT)/new_straps.txt w]; foreach n $new { puts $f $n }; close $f
# signal nets to reroute: from channel_hits.py over the input DEF (C_NETS, a file)
set hit {}
if {[info exists ::env(C_NETS)]} { set fh [open $::env(C_NETS)]; set hit [split [string trim [read $fh]]]; close $fh }
puts "signal nets to reroute: [llength $hit]"
if {[info exists ::env(C_DRY)] && $::env(C_DRY)} { exit 0 }
set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set_global_routing_layer_adjustment Metal2-Metal5 0.3
global_route -start_incremental -allow_congestion
foreach nm $hit {
    set n [$block findNet $nm]
    set w [$n getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
    $n clearGuides
    set its [$n getITerms]; set bts [$n getBTerms]; set sig [$n getSigType]
    # recreate the net (incremental GRT picks up created nets, not ripped ones)
    foreach it $its { $it disconnect }
    foreach bt $bts { $bt disconnect }
    odb::dbNet_destroy $n
    set n [odb::dbNet_create $block $nm]; $n setSigType $sig
    foreach it $its { $it connect $n }
    foreach bt $bts { $bt connect $n }
}
global_route -end_incremental -allow_congestion
set obs [eco_m2_reroute_obstructions $block {}]
detailed_route -droute_end_iter 64 -or_seed 42 -verbose 1 -output_drc $::env(C_OUT)/$top.drc
foreach o $obs { odb::dbObstruction_destroy $o }
set bad 0
foreach nm $hit { if {[[$block findNet $nm] getWire] eq "NULL"} { puts "ERROR: $nm unrouted"; incr bad } }
puts "unrouted after ECO: $bad"
if {$bad} { exit 1 }
check_antennas
write_db $::env(C_OUT)/$top.odb; write_def $::env(C_OUT)/$top.def; write_verilog $::env(C_OUT)/$top.nl.v
