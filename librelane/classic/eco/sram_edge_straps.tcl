# Extra Metal4 power straps along the SRAM macros' side edges.
#
# The SRAM supply pins are small Metal3 tabs (about 3 x 2.5 um) along the macro
# edges; sram_grid only connects where a Metal4 strap happens to cross one.
# On ace_hz_em_signoff4 two straps run along a side edge (VDD on the x 203
# column, VSS on x 837) and pick up ~74-104 tabs each; every other macro and
# net reaches the grid through 1-5 Via3 arrays (VSS on the x 520 macros: 1).
# Each macro's supply is one net inside the macro, so that is functionally
# sound, but EM then depends on where in the macro the current is drawn: with
# all of a macro's load at one side the 6-cut array reads 1.22x. One Metal4
# strap over each unserved side edge adds a Via3 at every same-net tab under
# it (PDK generate rule Via3_GEN_HH, sized to the tab), and the Via4 pattern
# of an existing full-height same-net strap up to every Metal5 strap it
# crosses. The macros themselves are not changed.
#
# The straps run from the net's lowest Metal5 strap to the first one above the
# top macro row, clear of the top-edge signal pins (gpio_14_CS, jtag_tms).
#
# Env: S_IN S_OUT ECO_TCL_DIR S_STRAPS="VSS:502.27 VDD:521.43 ..." (centre x, um)
#      [S_NETS=file of signal nets to reroute] [S_DRY=0]
source $::env(ECO_TCL_DIR)/eco_common.tcl
read_db $::env(S_IN)
set block [ord::get_db_block]; set top [$block getName]; set tech [ord::get_db_tech]
proc um {v} { return [expr {int(round($v * 2000))}] }
proc snap {v} { return [expr {int(round($v / 10.0)) * 10}] }
set W [um 5.04]
set M4 [$tech findLayer Metal4]
set SRAM gf180mcu_ocd_ip_sram__sram1024x8m8wm1
set MACRO_TOP_Y [um 1255.81]

proc net_shapes {block net layer} {
    set out {}
    foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {![$sb isVia] && [[$sb getTechLayer] getName] eq $layer} { lappend out $sb }
    } }
    return $out
}
proc cut_layer {sb} {
    set v [$sb getBlockVia]; if {$v eq "NULL"} { set v [$sb getTechVia] }
    foreach b [$v getBoxes] { if {[[$b getTechLayer] getType] eq "CUT"} { return [[$b getTechLayer] getName] } }
    return ""
}
# Via3 template: one sram_grid placed on a macro tab (PDK rule Via3_GEN_HH,
# Metal3 enclosure 0.13 / 0.165 um, so the array stays inside the tab)
set tpl3 NULL
foreach v [$block getVias] {
    if {![$v hasParams]} continue
    set p [$v getViaParams]
    if {[[$p getCutLayer] getName] eq "Via3" && [$v getViaGenerateRule] ne "NULL" && [[$v getViaGenerateRule] getName] eq "Via3_GEN_HH"
        && [$p getXBottomEnclosure] == 260 && [$p getYBottomEnclosure] == 330 && [$p getXTopEnclosure] == 260} { set tpl3 $v; break }
}
if {$tpl3 eq "NULL"} { puts "ERROR: no sram_grid Via3 to copy"; exit 1 }
set P3 [$tpl3 getViaParams]
set CUT [$P3 getXCutSize]; set SP [$P3 getXCutSpacing]
set ENCX [$P3 getXBottomEnclosure]; set ENCY [$P3 getYBottomEnclosure]
puts "Via3 template [$tpl3 getName]: cut $CUT spacing $SP Metal3 enclosure $ENCX/$ENCY"
proc via3_for {block tpl rows cols} {
    set name "se_via3_${rows}x${cols}"
    set v [$block findVia $name]; if {$v ne "NULL"} { return $v }
    set p [$tpl getViaParams]; $p setNumCutRows $rows; $p setNumCutCols $cols
    set v [odb::dbVia_create $block $name]; $v setViaParams $p; $v setViaGenerateRule [$tpl getViaGenerateRule]
    return $v
}
# macro pin Metal3 shapes of one net, in die coordinates
proc tabs {block net} {
    global SRAM
    set out {}
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getName] ne $SRAM} continue
        set ib [$inst getBBox]; set X0 [$ib xMin]; set Y0 [$ib yMin]; set Wd [expr {[$ib xMax] - $X0}]; set H [expr {[$ib yMax] - $Y0}]
        set o [$inst getOrient]
        foreach it [$inst getITerms] {
            if {[$it getNet] eq "NULL" || [[$it getNet] getName] ne $net} continue
            foreach mp [[$it getMTerm] getMPins] { foreach g [$mp getGeometry] {
                if {[[$g getTechLayer] getName] ne "Metal3"} continue
                switch $o {
                    R180 { lappend out [list [expr {$X0+$Wd-[$g xMax]}] [expr {$Y0+$H-[$g yMax]}] [expr {$X0+$Wd-[$g xMin]}] [expr {$Y0+$H-[$g yMin]}]] }
                    MY   { lappend out [list [expr {$X0+$Wd-[$g xMax]}] [expr {$Y0+[$g yMin]}] [expr {$X0+$Wd-[$g xMin]}] [expr {$Y0+[$g yMax]}]] }
                    R0   { lappend out [list [expr {$X0+[$g xMin]}] [expr {$Y0+[$g yMin]}] [expr {$X0+[$g xMax]}] [expr {$Y0+[$g yMax]}]] }
                    default { puts "ERROR: macro orientation $o not handled"; exit 1 }
                }
            } }
        }
    }
    return $out
}

set obst {}; set total3 0
foreach item $::env(S_STRAPS) {
    lassign [split $item :] net xc_um
    set other [expr {$net eq "VDD" ? "VSS" : "VDD"}]
    set x1 [snap [expr {[um $xc_um] - $W / 2}]]; set x2 [expr {$x1 + $W}]
    # extent: lowest same-net Metal5 strap to the first one above the top macro row
    set ys ""; set ye ""
    foreach s [net_shapes $block $net Metal5] {
        if {[$s getDX] < [um 1000]} continue
        if {$ys eq "" || [$s yMin] < $ys} { set ys [$s yMin] }
        if {[$s yMin] > $MACRO_TOP_Y && ($ye eq "" || [$s yMax] < $ye)} { set ye [$s yMax] }
    }
    # no PDN Metal4 of either net within 1 um
    foreach n [list $net $other] { foreach s [net_shapes $block $n Metal4] {
        if {[$s xMin] < $x2 + [um 1] && [$s xMax] > $x1 - [um 1] && [$s yMin] < $ye && [$s yMax] > $ys} {
            puts [format "ERROR: %s strap x %.2f overlaps %s Metal4 at x %.2f-%.2f" $net [expr {$x1/2000.0}] $n [expr {[$s xMin]/2000.0}] [expr {[$s xMax]/2000.0}]]; exit 1
        }
    } }
    # no block pin under the strap
    foreach bt [$block getBTerms] { foreach bp [$bt getBPins] { foreach bx [$bp getBoxes] {
        if {[$bx xMin] < $x2 && [$bx xMax] > $x1 && [$bx yMin] < $ye && [$bx yMax] > $ys} { puts "ERROR: pin [$bt getName] under the $net strap"; exit 1 }
    } } }
    set sw [lindex [[$block findNet $net] getSWires] 0]
    odb::dbSBox_create $sw $M4 $x1 $ys $x2 $ye STRIPE
    lappend obst [list Metal4 $x1 $ys $x2 $ye]
    # Via3 on every same-net tab under the strap
    set n3 0; set c3 0
    foreach t [tabs $block $net] {
        lassign $t tx1 ty1 tx2 ty2
        set ox1 [expr {max($tx1, $x1)}]; set ox2 [expr {min($tx2, $x2)}]
        if {$ox2 <= $ox1 || $ty2 <= $ty1} continue
        set cols [expr {($ox2 - $ox1 - 2 * $ENCX + $SP) / ($CUT + $SP)}]
        set rows [expr {($ty2 - $ty1 - 2 * $ENCY + $SP) / ($CUT + $SP)}]
        if {$cols < 1 || $rows < 1} continue
        set v [via3_for $block $tpl3 $rows $cols]
        odb::dbSBox_create $sw $v [snap [expr {($ox1 + $ox2) / 2}]] [snap [expr {($ty1 + $ty2) / 2}]] STRIPE
        incr n3; incr c3 [expr {$rows * $cols}]
    }
    # Via4: the pattern of an existing full-height 5.04 um same-net strap
    set tpl NULL
    foreach s [net_shapes $block $net Metal4] { if {[$s getDY] > [um 1500] && [$s getDX] == $W && [$s xMin] > [um 150]} { set tpl $s; break } }
    if {$tpl eq "NULL"} { puts "ERROR: no $net template strap"; exit 1 }
    set n4 0
    foreach s [[$block findNet $net] getSWires] { foreach sb [$s getWires] {
        if {![$sb isVia] || [cut_layer $sb] ne "Via4"} continue
        lassign [$sb getViaXY] vx vy
        if {$vx <= [$tpl xMin] || $vx >= [$tpl xMax] || $vy < $ys || $vy > $ye} continue
        set v [$sb getBlockVia]
        if {$v eq "NULL"} { odb::dbSBox_create $sw [$sb getTechVia] [expr {$x1 + $vx - [$tpl xMin]}] $vy STRIPE } else { odb::dbSBox_create $sw $v [expr {$x1 + $vx - [$tpl xMin]}] $vy STRIPE }
        incr n4
    } }
    incr total3 $n3
    puts [format "new %s Metal4 strap x %.2f-%.2f y %.2f-%.2f: %d Via3 arrays (%d cuts) on macro tabs, %d Via4 (template x %.2f)" $net [expr {$x1/2000.0}] [expr {$x2/2000.0}] [expr {$ys/2000.0}] [expr {$ye/2000.0}] $n3 $c3 $n4 [expr {[$tpl xMin]/2000.0}]]
}
set f [open $::env(S_OUT)/new_shapes.txt w]; foreach o $obst { puts $f $o }; close $f
set hit {}
if {[info exists ::env(S_NETS)]} { set fh [open $::env(S_NETS)]; set hit [split [string trim [read $fh]]]; close $fh }
puts "signal nets to reroute: [llength $hit]"
if {[info exists ::env(S_DRY)] && $::env(S_DRY)} {
    write_db $::env(S_OUT)/$top.odb; write_def $::env(S_OUT)/$top.def; exit 0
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
detailed_route -droute_end_iter 64 -or_seed 42 -verbose 1 -output_drc $::env(S_OUT)/$top.drc
foreach o $obs { odb::dbObstruction_destroy $o }
set bad 0
foreach nm $hit { if {[[$block findNet $nm] getWire] eq "NULL"} { puts "ERROR: $nm unrouted"; incr bad } }
puts "unrouted after ECO: $bad"
check_antennas
write_db $::env(S_OUT)/$top.odb; write_def $::env(S_OUT)/$top.def; write_verilog $::env(S_OUT)/$top.nl.v
if {$bad} { exit 1 }
