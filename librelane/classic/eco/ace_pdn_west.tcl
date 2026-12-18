# West supply entry of the ACE macro, built in the odb (issue #57).
#
# The organisers' template lands VDD and VSS on our west edge as twelve Metal2
# fingers (x 0..1 um). This adds, as special wires so routing, LVS, PDNSim and
# DRC all see them:
#   1. the bridges: Metal2 from x 0 to the far edge of the net's Metal4 ring,
#      with Via2 + Via3 stacks onto the ring (replaces the GDS-only
#      scripts/build_ace_pdn_bridges.py);
#   2. an under-ring stack over y WEST_Y0..WEST_Y1: Metal3 under both west ring
#      sides and Metal2 under the VDD side (and under the VSS side outside the
#      VDD finger band, where the VDD bridges cross under it), stitched to the
#      ring with Via2/Via3 tiles, so the ring carries the entry current on two
#      or three layers instead of one.
# The west band x 0..core_llx is closed to signal Metal2/Metal3 by
# ROUTING_OBSTRUCTIONS, and the first west signal pin (clk) is at y 218.95, so
# WEST_Y1 must stay below that with spacing.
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
        }
        dict set made $key $v
        return $v
    }

    # Tile cut arrays over x1..x2 by y1..y2 on a continuous 0.62 um cut pitch
    # in both directions: rows of 4, columns in groups of at most 3 (each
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
        set groups {}
        for {set i 0} {$i < $cols} {incr i 3} {
            set g [expr {min(3, $cols - $i)}]
            lappend groups [list $g [expr {$c0 + ($i + ($g - 1) / 2.0) * $pitch}]]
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

proc ace_pdn_west {template_def {ring {VSS 1.12 6.12 VDD 8.12 13.12}} {y0 2.0} {y1 212.0}} {
    namespace eval ace_pdn_west {}
    set F [ace_pdn_west::fingers $template_def]
    set R [dict create]
    foreach {net a b} $ring { dict set R $net [list $a $b] }
    set cuts 0
    # VDD finger band (with 1 um clearance): VSS Metal2 must stay out of it.
    set vdd_lo [expr {[lindex [lindex [dict get $F VDD] 0] 0] - 1.0}]
    set vdd_hi [expr {[lindex [lindex [dict get $F VDD] end] 1] + 1.0}]
    foreach net {VSS VDD} {
        lassign [dict get $R $net] rx1 rx2
        set sw [ace_pdn_west::swire $net]
        # The VDD ring side starts above the VSS ring's bottom side.
        set ny0 [expr {$net eq "VDD" ? $y0 + 7.0 : $y0}]
        # The outer net (VSS) crosses nothing, so its stack runs from the pad
        # edge, x 0..rx2, and its bridges are part of it. The inner net's
        # (VDD) bridges pass under the outer ring's Metal3; its stack stays
        # under its own ring, x rx1..rx2.
        set outer 1
        foreach other [dict keys $R] {
            if {$other ne $net && [lindex [dict get $R $other] 1] <= $rx1} { set outer 0 }
        }
        set sx1 [expr {$outer ? 0.0 : $rx1}]
        if {$net eq "VDD"} {
            set m2 [list [list $ny0 $y1]]
        } else {
            set m2 [list [list $ny0 $vdd_lo] [list $vdd_hi $y1]]
        }
        # 1. bridges. A finger inside the stack only needs its Metal2 run to
        #    the stack; one outside gets its own Metal3 pad and via stack.
        foreach span [dict get $F $net] {
            lassign $span fy1 fy2
            ace_pdn_west::box $sw Metal2 0 $fy1 $rx2 $fy2
            if {$fy1 < $ny0 || $fy2 > $y1} {
                ace_pdn_west::box $sw Metal3 $rx1 $fy1 $rx2 $fy2
                incr cuts [ace_pdn_west::tile $sw Via2 $rx1 $fy1 $rx2 $fy2]
                incr cuts [ace_pdn_west::tile $sw Via3 $rx1 $fy1 $rx2 $fy2]
            }
        }
        # 2. under-ring stack: Metal3 over the whole height, Metal2 where the
        #    other net's bridges do not cross; Via3 onto the ring, Via2 across.
        ace_pdn_west::box $sw Metal3 $sx1 $ny0 $rx2 $y1
        incr cuts [ace_pdn_west::tile $sw Via3 $rx1 $ny0 $rx2 $y1]
        foreach seg $m2 {
            lassign $seg a b
            if {$b - $a < 3.0} continue
            ace_pdn_west::box $sw Metal2 $sx1 $a $rx2 $b
            incr cuts [ace_pdn_west::tile $sw Via2 $sx1 $a $rx2 $b]
        }
    }
    puts "ace_pdn_west: bridges and under-ring stack y $y0..$y1, $cuts cuts"
}
