# West supply entry of the ACE macro, built in the odb (issue #57).
#
# The organisers' template lands VDD and VSS on our west edge as twelve Metal2
# fingers (x 0..1 um). This adds, as special wires so routing, LVS, PDNSim and
# DRC all see them:
#   1. the bridges: Metal2 from x 0 to the far edge of the net's Metal4 ring,
#      with Via2 + Via3 stacks onto the ring (replaces the GDS-only
#      scripts/build_ace_pdn_bridges.py);
#   2. an under-ring stack over y y0..y1: Metal3 under both west ring sides and
#      Metal2 under the VDD side (and under the VSS side outside the VDD finger
#      band, where the VDD bridges cross under it), stitched to the ring with
#      Via2/Via3 arrays, so the ring carries the entry current on three layers.
#      VSS (the outer ring) has its stack from x 0.3 so it also joins its
#      bridges; only the bridges themselves reach the slot edge.
#   3. Metal2 pins over each finger at x 0..1, so the macro's LEF/DEF has the
#      supply pins where the template puts them.
# Run straight after pdngen (pdn_cfg_ace_hz.tcl does), before routing.
# The west band x 0..core_llx is closed to signal Metal2/Metal3 by
# ROUTING_OBSTRUCTIONS, and the first west signal pin (clk) is at y 218.76, so
# y1 must stay below that with spacing.
#
# Usage, in OpenROAD with the block loaded:
#   source ace_pdn_west.tcl
#   ace_pdn_west <template_def> ?{VSS x1 x2 VDD x1 x2}? ?y0? ?y1?
# Ring defaults are config_ace_hz.yaml's core ring (5 um, offset 2, spacing 2,
# core llx 15.12): VSS 1.12..6.12, VDD 8.12..13.12.

namespace eval ace_pdn_west {
    variable dbu 2000
    proc um {v} { variable dbu; return [expr {int(round($v * $dbu))}] }

    # Supply fingers from the template DEF: {net {y1 y2 ...}} in um.
    proc fingers {def} {
        set f [open $def]; set t [read $f]; close $f
        regexp {UNITS DISTANCE MICRONS (\d+)} $t -> units
        set out [dict create]
        foreach net {VDD VSS} {
            if {![regexp "\\- $net \\+ NET.*?\\+ FIXED" $t block]} { error "no $net pin in $def" }
            set spans {}
            foreach {all x1 y1 x2 y2} [regexp -all -inline {LAYER Metal2 \( (\d+) (\d+) \) \( (\d+) (\d+) \)} $block] {
                if {$x1 != 0} { error "$net finger not on the west edge" }
                lappend spans [list [expr {$y1 / double($units)}] [expr {$y2 / double($units)}]]
            }
            if {[llength $spans] != 6} { error "$net: expected 6 fingers, got [llength $spans]" }
            dict set out $net [lsort -real -index 0 $spans]
        }
        return $out
    }

    proc swire {net} {
        set block [ord::get_db_block]
        set n [$block findNet $net]
        set sw [odb::dbSWire_create $n ROUTED]
        return $sw
    }

    proc box {sw layer x1 y1 x2 y2} {
        set l [[ord::get_db_tech] findLayer $layer]
        odb::dbSBox_create $sw $l [um $x1] [um $y1] [um $x2] [um $y2] STRIPE
    }

    # Cut arrays for the stack: GF180 generated-via geometry (0.26 um cuts on a
    # 0.62 um pitch, as pdngen's arrays here), 60 nm enclosure on every side,
    # 4 rows by as many columns as fit the strip width. Made once per cut
    # layer and column count from the parameters of a via pdngen made.
    variable made [dict create]
    proc array_via {cutlayer cols} {
        variable made
        set key "$cutlayer/$cols"
        if {[dict exists $made $key]} { return [dict get $made $key] }
        set block [ord::get_db_block]
        set src ""
        foreach v [$block getVias] {
            if {[$v hasParams] && [[[$v getViaParams] getCutLayer] getName] eq $cutlayer} { set src $v; break }
        }
        if {$src eq ""} { error "no generated $cutlayer via in the block to copy" }
        set p [$src getViaParams]
        $p setXCutSize 520; $p setYCutSize 520
        $p setXCutSpacing 720; $p setYCutSpacing 720
        $p setNumCutRows 4; $p setNumCutCols $cols
        foreach m {setXBottomEnclosure setYBottomEnclosure setXTopEnclosure setYTopEnclosure} { $p $m 120 }
        set name "ace_west_[string tolower $cutlayer]_${cols}x4"
        set v [$block findVia $name]
        if {$v eq "NULL"} {
            set v [odb::dbVia_create $block $name]
            $v setViaParams $p
            # The PDK generate rule too (ViaN_GEN_HH from the tech LEF): without
            # it write_def emits the via as raw RECTs, which Magic's DEF reader
            # mis-reads (ace_hz_em: 17193 Magic/KLayout XOR differences).
            $v setViaGenerateRule [$src getViaGenerateRule]
        }
        dict set made $key $v
        return $v
    }

    # Tile cut arrays over x1..x2 by y1..y2 on a continuous 0.62 um cut pitch
    # in both directions: rows of 4, columns in even groups of at most 3 (each
    # group its own via, so PDNSim, which puts one node at a via's centre,
    # sees the cuts spread across the strip as they are). Returns the cut
    # count.
    proc tile {sw cutlayer x1 y1 x2 y2} {
        set pitch 0.62; set cut 0.26; set enc 0.06
        set cols [expr {int(floor(($x2 - $x1 - 2 * $enc - $cut) / $pitch + 1e-6)) + 1}]
        if {$cols < 1} { return 0 }
        # x of each cut column, centred in the strip
        set span [expr {($cols - 1) * $pitch}]
        set c0 [expr {($x1 + $x2 - $span) / 2.0}]
        # groups as even as possible (4 -> 2+2, not 3+1): PDNSim gives each
        # via one node, and a lone column on a node line reads as carrying a
        # third of the array's current.
        set ng [expr {($cols + 2) / 3}]
        set groups {}; set i 0
        for {set k 0} {$k < $ng} {incr k} {
            set g [expr {$cols / $ng + ($k < $cols % $ng ? 1 : 0)}]
            lappend groups [list $g [expr {$c0 + ($i + ($g - 1) / 2.0) * $pitch}]]
            incr i $g
        }
        set th [expr {3 * $pitch + $cut + 2 * $enc}]
        set tp [expr {4 * $pitch}]
        set n 0
        for {set y [expr {$y1 + $th / 2.0}]} {$y + $th / 2.0 <= $y2 + 1e-6} {set y [expr {$y + $tp}]} {
            foreach grp $groups {
                lassign $grp g cx
                odb::dbSBox_create $sw [array_via $cutlayer $g] [um $cx] [um $y] STRIPE
                incr n [expr {4 * $g}]
            }
        }
        return $n
    }
}

# The net's Metal5 ring sides: horizontal Metal5 wires lying wholly below or
# above the core.
proc ace_pdn_west::m5_ring_sides {blk net core} {
    set m5l [[ord::get_db_tech] findLayer Metal5]; set out {}
    foreach sw [[$blk findNet $net] getSWires] { foreach sb [$sw getWires] {
        if {[$sb isVia] || [$sb getTechLayer] ne $m5l} continue
        if {[$sb yMax] <= [$core yMin] || [$sb yMin] >= [$core yMax]} { lappend out $sb }
    } }
    return $out
}

# Drop pdngen's generated vias whose cut array lands on or within one cut
# spacing of an ace_west_* array on the same net and cut layer. The west
# columns are tiled on their own cut grid for their whole height, so where a
# Metal5 strap crosses the ring pdngen's strap-to-ring array sat on top of a
# tile on a different grid: merged and too-close cuts, V4.1/V4.2a/V4.2b
# (ace_hz_em sign-off, 10608 KLayout DRC errors). The tile keeps the strap
# connected: the strap and the column are the same net on Metal5. Returns
# "vias cuts" removed.
proc ace_pdn_west::cut_extent {sb} {
    set v [$sb getBlockVia]
    if {$v eq "NULL" || ![$v hasParams]} { return {} }
    set p [$v getViaParams]
    set cols [$p getNumCutCols]; set rows [$p getNumCutRows]
    set w [expr {$cols * [$p getXCutSize] + ($cols - 1) * [$p getXCutSpacing]}]
    set h [expr {$rows * [$p getYCutSize] + ($rows - 1) * [$p getYCutSpacing]}]
    lassign [$sb getViaXY] x y
    set x [expr {$x + [$p getXOrigin]}]; set y [expr {$y + [$p getYOrigin]}]
    return [list [[$p getCutLayer] getName] [expr {$x - $w / 2}] [expr {$y - $h / 2}] \
                [expr {$x + $w / 2}] [expr {$y + $h / 2}] [expr {$rows * $cols}]]
}
proc ace_pdn_west::drop_overlapped_vias {blk {space_um 0.36}} {
    set sp [um $space_um]; set nv 0; set nc 0
    foreach net {VDD VSS} {
        set ace {}; set others {}
        foreach sw [[$blk findNet $net] getSWires] { foreach sb [$sw getWires] {
            if {![$sb isVia]} continue
            set e [cut_extent $sb]; if {$e eq ""} continue
            if {[string match ace_west_* [[$sb getBlockVia] getName]]} { lappend ace $e } else { lappend others [list $sb $e] }
        } }
        foreach o $others {
            lassign $o sb e; lassign $e cl x1 y1 x2 y2 n
            foreach a $ace {
                lassign $a acl ax1 ay1 ax2 ay2
                if {$acl ne $cl} continue
                if {$x1 < $ax2 + $sp && $ax1 < $x2 + $sp && $y1 < $ay2 + $sp && $ay1 < $y2 + $sp} {
                    odb::dbSBox_destroy $sb; incr nv; incr nc $n; break
                }
            }
        }
    }
    return [list $nv $nc]
}

# Supply pins: the organisers' template (A12_ACE.def) gives VDD and VSS as six
# Metal2 fingers each on the west edge, and that is all the parent connects to.
# pdngen (PDN_ENABLE_PINS) also makes Metal3-5 pins wherever its ring and straps
# meet the die edge (~55 per net on the S, N and E edges); they are dropped here
# so the abstract matches the template exactly, as in the integrated v8-8 block.
# The metal stays. Only the Metal2 finger pins remain.
proc ace_pdn_west::refit_pins {blk} {
    set kept 0; set dropped 0
    foreach net {VDD VSS} {
        set n [$blk findNet $net]
        if {$n eq "NULL"} continue
        foreach bt [$n getBTerms] { foreach bp [$bt getBPins] {
            set boxes {}; set grid 0
            foreach b [$bp getBoxes] {
                set lay [$b getTechLayer]
                if {[lsearch {Metal3 Metal4 Metal5} [$lay getName]] >= 0} { set grid 1; incr dropped; continue }
                lappend boxes [list $lay [$b xMin] [$b yMin] [$b xMax] [$b yMax]]; incr kept
            }
            if {!$grid} continue
            set st [$bp getPlacementStatus]
            odb::dbBPin_destroy $bp
            if {$boxes eq {}} continue
            set np [odb::dbBPin_create $bt]
            foreach bx $boxes { lassign $bx lay x1 y1 x2 y2; odb::dbBox_create $np $lay $x1 $y1 $x2 $y2 }
            $np setPlacementStatus $st
        } }
    }
    puts "ace_pdn_west: supply pins: $kept Metal2 boxes kept, $dropped Metal3-5 boxes dropped"
}

proc ace_pdn_west {template_def {ring {VSS 1.12 6.12 VDD 8.12 13.12}} {y0 2.0} {y1all 212.0}} {
    namespace eval ace_pdn_west {}
    set F [ace_pdn_west::fingers $template_def]
    set R [dict create]
    foreach {net a b} $ring { dict set R $net [list $a $b] }
    # The ring must be where we were told: a Metal4 ring side of each net at
    # exactly rx1..rx2 (catches a changed PDN_CORE_RING_* or margin).
    foreach net [dict keys $R] {
        lassign [dict get $R $net] a b
        set ok 0
        foreach sw [[[ord::get_db_block] findNet $net] getSWires] { foreach sb [$sw getWires] {
            if {![$sb isVia] && [[$sb getTechLayer] getName] eq "Metal4"
                && [$sb xMin] == [ace_pdn_west::um $a] && [$sb xMax] == [ace_pdn_west::um $b]} { set ok 1 }
        } }
        if {!$ok} { error "ace_pdn_west: no $net Metal4 ring side at x $a..$b" }
    }
    set cuts 0
    # VDD finger band (with 1 um clearance): VSS Metal2 must stay out of it.
    set vdd_lo [expr {[lindex [lindex [dict get $F VDD] 0] 0] - 1.0}]
    set vdd_hi [expr {[lindex [lindex [dict get $F VDD] end] 1] + 1.0}]
    foreach net {VSS VDD} {
        lassign [dict get $R $net] rx1 rx2
        set sw [ace_pdn_west::swire $net]
        # The VDD ring side starts above the VSS ring's bottom side.
        set ny0 [expr {$net eq "VDD" ? $y0 + 7.0 : $y0}]
        # Per-net top of the stack: ACE_WEST_Y1_<net> (experiments) or y1.
        set y1 $y1all
        if {[info exists ::env(ACE_WEST_Y1_$net)] && $::env(ACE_WEST_Y1_$net) ne ""} { set y1 $::env(ACE_WEST_Y1_$net) }
        # The outer net (VSS) crosses nothing, so its stack runs from near the
        # pad edge, x 0.3..rx2, and its bridges are part of it. The inner net's
        # (VDD) bridges pass under the outer ring's Metal3; its stack stays
        # under its own ring, x rx1..rx2.
        set outer 1
        foreach other [dict keys $R] {
            if {$other ne $net && [lindex [dict get $R $other] 1] <= $rx1} { set outer 0 }
        }
        # 0.3 um back from the slot edge: only the bridges touch x 0.
        set sx1 [expr {$outer ? 0.3 : $rx1}]
        if {$net eq "VDD"} {
            set m2 [list [list $ny0 $y1]]
        } else {
            set m2 [list [list $ny0 [expr {min($vdd_lo, $y1)}]] [list $vdd_hi $y1]]
        }
        # Ballast: the bridges stay apart from the stack's Metal2 and reach
        # the column only through their own Via2 array at the ring's east
        # edge, so the top finger stops feeding the whole north side alone.
        # ACE_WEST_BALLAST = Via2 columns per finger (rows of 0.62 um fill the
        # finger: 12 cuts per column on a 9.5 um finger, 16 on 10.25 um):
        # one number for every finger, or {VSS {c1..c6} VDD {c1..c6}} bottom
        # to top; a single 0 = off (bridges join the stack Metal2 directly);
        # in a list every finger needs at least 1, since its bridge is cut
        # off from the stack Metal2 and reaches the column only through its
        # array. The default is graded: the lower fingers, whose
        # path north is longer, get more cuts (less resistance) so the six
        # share the load more evenly. The top ones carry the most: VDD gets 5
        # (60 cuts; 4 puts its busiest via group over the limit in the stress
        # case), VSS 4 (48 cuts; 5 lets that finger itself go to 1.01x once
        # the checker stops counting modelled metal twice). EM review rounds
        # 3-5, 18 Dec 2026.
        set bspec [expr {[info exists ::env(ACE_WEST_BALLAST)] && $::env(ACE_WEST_BALLAST) ne "" ? $::env(ACE_WEST_BALLAST) : {VSS {6 9 9 9 5 4} VDD {6 8 8 8 5 5}}}]
        if {[llength $bspec] == 1} {
            set bcols [lrepeat 6 $bspec]
        } else {
            set bcols [dict get $bspec $net]
        }
        if {[llength $bcols] != [llength [dict get $F $net]]} { error "ace_pdn_west: ACE_WEST_BALLAST needs one column count per $net finger ([llength [dict get $F $net]]), got {$bcols}" }
        set ballast [tcl::mathfunc::max {*}$bcols]
        if {$ballast > 0 && [tcl::mathfunc::min {*}$bcols] < 1} { error "ace_pdn_west: a $net finger with 0 ballast columns would float (got {$bcols})" }
        # the array must sit on the net's own stack Metal3, east of the other net
        set blim [expr {$rx2 - ($outer ? $sx1 : $rx1)}]
        if {0.62 * $ballast - 0.24 > $blim + 1e-6} { error "ace_pdn_west: $ballast Via2 columns do not fit $net's ring ($blim um)" }
        if {$ballast > 0} {
            set cut_m2 {}
            foreach seg $m2 {
                lassign $seg a b
                foreach span [lsort -real -index 0 [dict get $F $net]] {
                    lassign $span fy1 fy2
                    if {$fy2 + 0.5 <= $a || $fy1 - 0.5 >= $b} continue
                    if {$fy1 - 0.5 > $a} { lappend cut_m2 [list $a [expr {$fy1 - 0.5}]] }
                    set a [expr {$fy2 + 0.5}]
                }
                if {$b > $a} { lappend cut_m2 [list $a $b] }
            }
            set m2 $cut_m2
        }
        # 1. bridges. A finger inside the stack only needs its Metal2 run to
        #    the stack; one outside gets its own Metal3 pad and via stack.
        set nt [[ord::get_db_block] findNet $net]
        set bt [lindex [$nt getBTerms] 0]
        if {$bt eq ""} { set bt [odb::dbBTerm_create $nt $net]; $bt setSigType [$nt getSigType]; $bt setIoType INOUT }
        set m2l [[ord::get_db_tech] findLayer Metal2]
        set fk 0
        foreach span [lsort -real -index 0 [dict get $F $net]] {
            lassign $span fy1 fy2
            set ncol [lindex $bcols $fk]; incr fk
            ace_pdn_west::box $sw Metal2 0 $fy1 $rx2 $fy2
            # 3. pin over the finger
            set bp [odb::dbBPin_create $bt]
            odb::dbBox_create $bp $m2l 0 [ace_pdn_west::um $fy1] [ace_pdn_west::um 1.0] [ace_pdn_west::um $fy2]
            $bp setPlacementStatus FIRM
            if {$ncol > 0 && $fy1 >= $ny0 && $fy2 <= $y1} {
                # the finger's only Via2 into the column, at the ring's east edge
                set wb [expr {0.62 * $ncol - 0.24}]
                incr cuts [ace_pdn_west::tile $sw Via2 [expr {$rx2 - $wb}] $fy1 $rx2 $fy2]
            }
            if {$fy1 < $ny0 || $fy2 > $y1} {
                ace_pdn_west::box $sw Metal3 $rx1 $fy1 $rx2 $fy2
                incr cuts [ace_pdn_west::tile $sw Via2 $rx1 $fy1 $rx2 $fy2]
                incr cuts [ace_pdn_west::tile $sw Via3 $rx1 $fy1 $rx2 $fy2]
            }
        }
        # 2. under-ring stack: Metal3 over the whole height, Metal2 where the
        #    other net's bridges do not cross; Via3 onto the ring, Via2 across.
        #    The inner net's stack also covers the core margin east of its
        #    ring (to 0.5 um short of the core; signal routing is kept out of
        #    the band below y 214), for more Metal2/Metal3 width.
        set sx2 [expr {$outer ? $rx2 : $rx2 + 1.5}]
        ace_pdn_west::box $sw Metal3 $sx1 $ny0 $sx2 $y1
        incr cuts [ace_pdn_west::tile $sw Via3 $rx1 $ny0 $rx2 $y1]
        foreach seg $m2 {
            lassign $seg a b
            if {$b - $a < 3.0} continue
            ace_pdn_west::box $sw Metal2 $sx1 $a $sx2 $b
            incr cuts [ace_pdn_west::tile $sw Via2 $sx1 $a $sx2 $b]
        }
    }
    # 4. Metal5 west columns over the ring sides, stitched with Via4: the
    #    ring's Metal4 alone (5 um) cannot carry the entry current north.
    #    ACE_WEST_M5 = {net y_lo y_hi ...}. The outer (VSS) column runs from
    #    x 0.3 and joins the net's own Metal5 ring sides top and bottom; the
    #    other net's Metal5 straps and ring sides that cross it are cut back
    #    to start at that net's own ring (they only reached the slot edge for
    #    pins the template does not use). refit_pins then clips the supply
    #    pins to what is left. The inner (VDD) column runs from y_lo up into
    #    its own north ring side; the outer net's straps crossing it are
    #    trimmed ("trim") or it is split around them ("split").
    # y_lo/y_hi may be "core" for the core's own bottom/top edge, or "ring"
    # for the outer edge of the net's own Metal5 ring side below/above, so the
    # column joins that side directly (the other net's ring sides that cross
    # the column are cut back like its straps). Via4 stitching stays inside
    # the core rows, clear of the ring corners' own vias.
    set m5 [expr {[info exists ::env(ACE_WEST_M5)] ? $::env(ACE_WEST_M5) : {VSS ring ring VDD 107.6 ring}}]
    set blk [ord::get_db_block]; set m5l [[ord::get_db_tech] findLayer Metal5]
    set core [$blk getCoreArea]
    set core_lly [expr {[$core yMin] / 2000.0}]; set core_ury [expr {[$core yMax] / 2000.0}]
    # Inner column: "trim" cuts the outer net's straps back to start just
    # east of the inner ring (they then reach their own west ring only through
    # the core grid), so the inner column runs unbroken; "split" breaks the
    # column at each crossing and bridges it with a Metal3 jumper.
    set inner_mode [expr {[info exists ::env(ACE_WEST_INNER)] ? $::env(ACE_WEST_INNER) : "trim"}]
    foreach {net ylo yhi} $m5 {
        lassign [dict get $R $net] rx1 rx2
        # the net's own Metal5 ring sides below and above the core
        set rlo $core_lly; set rhi $core_ury
        foreach sb [ace_pdn_west::m5_ring_sides $blk $net $core] {
            if {[$sb yMax] <= [$core yMin]} { set rlo [expr {min($rlo, [$sb yMin] / 2000.0)}] } else { set rhi [expr {max($rhi, [$sb yMax] / 2000.0)}] }
        }
        set vlo [expr {$ylo eq "ring" || $ylo eq "core" ? $core_lly : $ylo}]
        set vhi [expr {$yhi eq "ring" || $yhi eq "core" ? $core_ury : $yhi}]
        if {$ylo eq "core"} { set ylo $core_lly } elseif {$ylo eq "ring"} { set ylo $rlo }
        if {$yhi eq "core"} { set yhi $core_ury } elseif {$yhi eq "ring"} { set yhi $rhi }
        set outer 1
        foreach other [dict keys $R] { if {$other ne $net && [lindex [dict get $R $other] 1] <= $rx1} { set outer 0 } }
        set cx1 [expr {$outer ? 0.3 : $rx1}]
        # The inner column also widens east over the core margin (to 0.5 um
        # short of the core) so Metal5 takes more of the north current from
        # the ring's Metal4, which carries 40% of it at equal width.
        set cx2 [expr {$outer ? $rx2 : $rx2 + 1.5}]
        set cross {}
        foreach other [dict keys $R] {
            if {$other eq $net} continue
            lassign [dict get $R $other] ox1 ox2
            foreach sw [[$blk findNet $other] getSWires] { foreach sb [$sw getWires] {
                if {[$sb isVia] || [$sb getTechLayer] ne $m5l} continue
                if {[$sb yMax] <= [ace_pdn_west::um [expr {$ylo - 1.0}]] || [$sb yMin] >= [ace_pdn_west::um [expr {$yhi + 1.0}]]} continue
                if {[$sb xMin] >= [ace_pdn_west::um [expr {$cx2 + 1.0}]] || [$sb xMax] <= [ace_pdn_west::um $cx1]} continue
                if {$outer} {
                    lappend trim [list $other $sb $ox1]
                } elseif {$inner_mode eq "trim"} {
                    lappend trim [list $other $sb [expr {$cx2 + 1.0}]]
                } else {
                    lappend cross [list [expr {[$sb yMin]/2000.0}] [expr {[$sb yMax]/2000.0}]]
                }
            } }
        }
        if {[info exists trim]} {
            foreach t $trim {
                lassign $t other sb ox1
                set xs [$sb xMax]; set ya [$sb yMin]; set yb [$sb yMax]
                odb::dbSBox_destroy $sb
                odb::dbSBox_create [ace_pdn_west::swire $other] $m5l [ace_pdn_west::um $ox1] $ya $xs $yb STRIPE
            }
            puts "ace_pdn_west: [llength $trim] Metal5 straps cut back from the $net column"
            unset trim
        }
        # The inner column is split around the outer net's straps (1 um
        # clear); a Metal3 jumper under the ring carries the current past each
        # crossing (Metal2 stays free for the west signal pins).
        set segs {}; set from $ylo
        foreach c [lsort -real -index 0 $cross] {
            lassign $c ca cb
            if {$ca - 1.0 - $from >= 3.0} { lappend segs [list $from [expr {$ca - 1.0}]] }
            set from [expr {$cb + 1.0}]
            if {$cb > $y1all} {
                set ja [expr {max($ca - 20.0, $y1all + 1.0)}]; set jb [expr {$cb + 20.0}]
                set jsw [ace_pdn_west::swire $net]
                ace_pdn_west::box $jsw Metal3 $rx1 $ja $rx2 $jb
                incr cuts [ace_pdn_west::tile $jsw Via3 $rx1 $ja $rx2 $jb]
            }
        }
        if {$yhi - $from >= 3.0} { lappend segs [list $from $yhi] }
        foreach sg $segs {
            lassign $sg sa sb_
            set sw [ace_pdn_west::swire $net]
            ace_pdn_west::box $sw Metal5 $cx1 $sa $cx2 $sb_
            set ta [expr {max($sa, $vlo)}]; set tb [expr {min($sb_, $vhi)}]
            if {$tb - $ta >= 3.0} { incr cuts [ace_pdn_west::tile $sw Via4 $rx1 $ta $rx2 $tb] }
        }
    }
    lassign [ace_pdn_west::drop_overlapped_vias $blk] dv dc
    puts "ace_pdn_west: dropped $dv pdngen vias ($dc cuts) under the west columns' tiles"
    ace_pdn_west::refit_pins $blk
    puts "ace_pdn_west: bridges, pins, under-ring stack y $y0..$y1all and Metal5 columns, $cuts cuts"
}
