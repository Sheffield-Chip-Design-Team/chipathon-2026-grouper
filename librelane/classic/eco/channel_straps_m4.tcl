# Extra Metal4 power straps in the channel between the two SRAM rows.
#
# The core grid ties each net's Metal1 rails up every 180 um. In the channel,
# where CTS put its clkbuf_16 clusters, one 180 um rail span carries all its
# cells' current: on ace_hz_em_signoff4 a VDD rail at (387, 576) read 1.15x
# (ram) / 1.00x (stress) of the Metal1 EM limit. A Metal2 strap in the gap would
# cover 15-40 signal pins per 5 um (only the existing straps are pin-free), and
# detailed routing stalled at ~950 shorts. So the new straps are on Metal4: a
# small Via1-Via2-Via3 stack (PDK generate rules, 1 x 3 cuts) at every same-net
# rail, and the existing Via4 pattern up to the net's Metal5 strap across the
# channel. Only the stacks' 1.5 um landing pads sit over the rails, between pin rows.
#
# Env: C_IN C_OUT ECO_TCL_DIR C_ONLY="VDD:480.28 ..." (new strap x1, um)
#      [C_NETS=file of signal nets to reroute] [C_DRY=0] [C_GAP_UM=4.0]
source $::env(ECO_TCL_DIR)/eco_common.tcl
read_db $::env(C_IN)
set block [ord::get_db_block]; set top [$block getName]; set tech [ord::get_db_tech]
proc um {v} { return [expr {int(round($v * 2000))}] }
set gap [expr {[info exists ::env(C_GAP_UM)] ? $::env(C_GAP_UM) : 4.0}]
set L(Metal1) [$tech findLayer Metal1]; set L(Metal3) [$tech findLayer Metal3]; set L(Metal4) [$tech findLayer Metal4]
# small stack vias from the design's own PDK-rule vias, 1 row x 3 cuts
proc small_via {block name tpl cols} {
    set v [$block findVia $name]; if {$v ne "NULL"} { return $v }
    set t [$block findVia $tpl]; set p [$t getViaParams]
    $p setNumCutRows 1; $p setNumCutCols $cols
    set v [odb::dbVia_create $block $name]; $v setViaParams $p; $v setViaGenerateRule [$t getViaGenerateRule]
    return $v
}
set V1 [small_via $block ch_via1_1x3 via1_2_6160_1200_1_6_1040_1040 3]
set V2 [small_via $block ch_via2_1x3 via2_3_5160_10080_4_4_1240_1240 3]
set V3 [small_via $block ch_via3_1x3 via3_4_10080_10080_4_4_1240_1240 3]
foreach v [list $V1 $V2 $V3] {
    set d {}; foreach bx [$v getBoxes] { set l [[$bx getTechLayer] getName]; if {[[$bx getTechLayer] getType] ne "CUT"} { lappend d [format "%s %.2fx%.2f" $l [expr {[$bx getDX]/2000.0}] [expr {[$bx getDY]/2000.0}]] } }
    puts "[$v getName]: [join $d {, }]"
}
proc net_shapes {block net layer} {
    set out {}
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {![$sb isVia] && [[$sb getTechLayer] getName] eq $layer} { lappend out $sb }
    } }
    return $out
}
set new {}; set obst {}
foreach {net other} {VDD VSS VSS VDD} {
    # this net's Metal1 rails in the channel, the other net's Metal3 shapes, this net's Metal5 strap in the channel
    set rails {}; foreach s [net_shapes $block $net Metal1] { if {[$s yMin] > [um 540] && [$s yMax] < [um 740] && [$s getDX] > [um 100]} { lappend rails $s } }
    # every PDN Metal3 shape (both nets): a pad within 1 um of a same-net strap
    # leaves a sub-0.28 um notch (M3.2a; ace_hz_em_signoff5 at 572.9, 635.0)
    set m3o [concat [net_shapes $block $other Metal3] [net_shapes $block $net Metal3]]
    set m5 NULL; foreach s [net_shapes $block $net Metal5] { if {[$s yMin] > [um 540] && [$s yMax] < [um 740] && [$s getDX] > [um 1000]} { set m5 $s } }
    # template: an existing full-height Metal4 strap of this net crossing $m5, for its Via4 pattern
    set tpl NULL; foreach s [net_shapes $block $net Metal4] { if {[$s getDY] > [um 1500] && [$s getDX] == [um 5.04] && [$s xMin] > [um 300] && [$s xMin] < [um 700]} { set tpl $s; break } }
    set tv {}
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {![$sb isVia]} continue
        set v [$sb getBlockVia]; if {$v eq "NULL" || ![$v hasParams]} continue
        if {[[[$v getViaParams] getCutLayer] getName] ne "Via4"} continue
        lassign [$sb getViaXY] vx vy
        if {$vx > [$tpl xMin] && $vx < [$tpl xMax] && $vy > [$m5 yMin] && $vy < [$m5 yMax]} { lappend tv [list $v [expr {$vx - [$tpl xMin]}] $vy] }
    } }
    set sw [lindex [[$block findNet $net] getSWires] 0]
    foreach item $::env(C_ONLY) {
        lassign [split $item :] n x1u; if {$n ne $net} continue
        set x1 [um $x1u]; set x2 [expr {$x1 + [um 5.04]}]; set xc [expr {($x1 + $x2) / 2}]
        set ys [um 552.42]; set ye [um 725.50]
        odb::dbSBox_create $sw $L(Metal4) $x1 $ys $x2 $ye STRIPE
        lappend obst [list Metal4 $x1 $ys $x2 $ye]
        set ns 0; set skip 0
        foreach r $rails {
            set yc [expr {([$r yMin] + [$r yMax]) / 2}]
            if {$yc < $ys || $yc > $ye || [$r xMin] > $xc || [$r xMax] < $xc} continue
            # keep the Metal3 pad 1 um clear of any PDN Metal3
            set clash 0
            foreach o $m3o { if {[$o xMin] < $xc + [um 2] && [$o xMax] > $xc - [um 2] && [$o yMin] < $yc + [um 1.4] && [$o yMax] > $yc - [um 1.4]} { set clash 1 } }
            if {$clash} { incr skip; continue }
            foreach v [list $V1 $V2 $V3] { odb::dbSBox_create $sw $v $xc $yc STRIPE }
            foreach {l hw hh} {Metal2 1000 300 Metal3 900 400} { lappend obst [list $l [expr {$xc - $hw}] [expr {$yc - $hh}] [expr {$xc + $hw}] [expr {$yc + $hh}]] }
            incr ns
        }
        foreach t $tv { lassign $t v dx vy; odb::dbSBox_create $sw $v [expr {$x1 + $dx}] $vy STRIPE }
        lappend new [list $net $x1 $ys $x2 $ye]
        puts [format "new %s Metal4 strap x %.2f-%.2f: %d rail stacks (%d skipped near %s Metal3), %d Via4 to Metal5 y %.2f" $net [expr {$x1/2000.0}] [expr {$x2/2000.0}] $ns $skip $other [llength $tv] [expr {[$m5 yMin]/2000.0}]]
    }
}
set f [open $::env(C_OUT)/new_shapes.txt w]; foreach o $obst { puts $f $o }; close $f
set hit {}
if {[info exists ::env(C_NETS)]} { set fh [open $::env(C_NETS)]; set hit [split [string trim [read $fh]]]; close $fh }
puts "signal nets to reroute: [llength $hit]"
if {[info exists ::env(C_DRY)] && $::env(C_DRY)} {
    write_db $::env(C_OUT)/$top.odb; write_def $::env(C_OUT)/$top.def; exit 0
}
set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set_global_routing_layer_adjustment Metal2-Metal5 0.3
global_route -start_incremental -allow_congestion
foreach nm $hit {
    set n [$block findNet $nm]
    set w [$n getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
    $n clearGuides
    set its [$n getITerms]; set bts [$n getBTerms]; set sig [$n getSigType]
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
check_antennas
write_db $::env(C_OUT)/$top.odb; write_def $::env(C_OUT)/$top.def; write_verilog $::env(C_OUT)/$top.nl.v
if {$bad} { exit 1 }
