# Keep diode access vias clear of actual Metal2 power geometry.
# Placement blockages are deliberately distinct from routing obstructions.
namespace eval diode_pdn {
    variable margin_um 0.6
    variable cached_rects {}
}

proc diode_pdn::overlaps {a b} {
    lassign $a ax0 ay0 ax1 ay1
    lassign $b bx0 by0 bx1 by1
    expr {$ax0 < $bx1 && $ax1 > $bx0 && $ay0 < $by1 && $ay1 > $by0}
}

proc diode_pdn::contains {outer inner} {
    lassign $outer ax0 ay0 ax1 ay1
    lassign $inner bx0 by0 bx1 by1
    expr {$ax0 <= $bx0 && $ay0 <= $by0 && $ax1 >= $bx1 && $ay1 >= $by1}
}

proc diode_pdn::area_compare {a b} {
    lassign $a ax0 ay0 ax1 ay1
    lassign $b bx0 by0 bx1 by1
    set area_a [expr {($ax1-$ax0)*($ay1-$ay0)}]
    set area_b [expr {($bx1-$bx0)*($by1-$by0)}]
    expr {$area_a > $area_b ? -1 : ($area_a < $area_b ? 1 : 0)}
}

proc diode_pdn::coords {box} {
    list [$box xMin] [$box yMin] [$box xMax] [$box yMax]
}

proc diode_pdn::rectangles {} {
    variable margin_um
    variable cached_rects
    if {[llength $cached_rects]} {return $cached_rects}
    set block [ord::get_db_block]
    set layer [[ord::get_db_tech] findLayer Metal2]
    if {$layer eq "NULL"} {error "DIODE_PDN: Metal2 is not present in this technology"}
    set dbu [$block getDbUnitsPerMicron]
    set margin [expr {int(ceil($margin_um*$dbu))}]
    set core [coords [$block getCoreArea]]
    lassign $core cx0 cy0 cx1 cy1
    set rectangles {}
    foreach net [$block getNets] {
        if {[$net getSigType] ni {POWER GROUND}} {continue}
        foreach swire [$net getSWires] {
            foreach shape [$swire getWires] {
                set boxes {}
                if {[$shape isVia]} {
                    # Tcl bindings require an output vector for getViaLayerBoxes.
                    # Inspect the via definition and use its placed bounding
                    # box conservatively when it touches Metal2.
                    set via [$shape getTechVia]
                    if {$via eq "NULL"} {set via [$shape getBlockVia]}
                    if {$via eq "NULL"} {error "DIODE_PDN: power via has no definition"}
                    foreach via_box [$via getBoxes] {
                        if {[$via_box getTechLayer] eq $layer} {
                            set boxes [list $shape]
                            break
                        }
                    }
                } elseif {[$shape getTechLayer] eq $layer} {
                    set boxes [list $shape]
                }
                foreach box $boxes {
                    lassign [coords $box] x0 y0 x1 y1
                    set expanded [list [expr {max($cx0,$x0-$margin)}] [expr {max($cy0,$y0-$margin)}] [expr {min($cx1,$x1+$margin)}] [expr {min($cy1,$y1+$margin)}]]
                    lassign $expanded a b c d
                    if {$a < $c && $b < $d} {lappend rectangles $expanded}
                }
            }
        }
    }
    if {![llength $rectangles]} {error "DIODE_PDN: no Metal2 power shapes found; generate the PDN first"}
    # Via landing boxes normally lie inside a stripe. Remove contained boxes
    # to avoid thousands of redundant placement blockages.
    set kept {}
    foreach rect [lsort -command diode_pdn::area_compare [lsort -unique $rectangles]] {
        set contained 0
        foreach other $kept {
            if {[contains $other $rect]} {set contained 1; break}
        }
        if {!$contained} {lappend kept $rect}
    }
    set cached_rects [lsort $kept]
    return $cached_rects
}

# Fixed macros, taps and endcaps already exclude movable cells. A hard
# blockage over one makes OpenDP report that fixed cell outside legal rows.
# Subtract their exact footprints from the placement restriction only;
# the independent diode access check retains the full power envelope.
proc diode_pdn::placement_rectangles {} {
    set rectangles [rectangles]
    foreach inst [[ord::get_db_block] getInsts] {
        if {[$inst getPlacementStatus] ni {FIRM LOCKED}} {continue}
        set fixed [coords [$inst getBBox]]
        lassign $fixed fx0 fy0 fx1 fy1
        set remaining {}
        foreach rect $rectangles {
            if {![overlaps $rect $fixed]} {lappend remaining $rect; continue}
            lassign $rect x0 y0 x1 y1
            set ix0 [expr {max($x0,$fx0)}]
            set iy0 [expr {max($y0,$fy0)}]
            set ix1 [expr {min($x1,$fx1)}]
            set iy1 [expr {min($y1,$fy1)}]
            foreach part [list [list $x0 $y0 $ix0 $y1] [list $ix1 $y0 $x1 $y1] [list $ix0 $y0 $ix1 $iy0] [list $ix0 $iy1 $ix1 $y1]] {
                lassign $part a b c d
                if {$a < $c && $b < $d} {lappend remaining $part}
            }
        }
        set rectangles $remaining
    }
    return [lsort -unique $rectangles]
}

proc diode_pdn::hard_boxes {} {
    set boxes [dict create]
    foreach blockage [[ord::get_db_block] getBlockages] {
        if {![$blockage isSoft]} {dict set boxes [coords [$blockage getBBox]] 1}
    }
    return $boxes
}

proc diode_pdn::reserve {} {
    set block [ord::get_db_block]
    set existing [hard_boxes]
    set added 0
    foreach rect [placement_rectangles] {
        if {![dict exists $existing $rect]} {
            lassign $rect x0 y0 x1 y1
            odb::dbBlockage_create $block $x0 $y0 $x1 $y1
            incr added
        }
    }
    puts "DIODE_PDN: reserved [llength [rectangles]] Metal2 power envelopes; added $added hard placement blockages (fixed cells excluded)"
}

proc diode_pdn::require_reserved {} {
    set existing [hard_boxes]
    foreach rect [placement_rectangles] {
        if {![dict exists $existing $rect]} {
            error "DIODE_PDN: placement keepouts missing; restart at OpenROAD.GlobalPlacement with the guard installed"
        }
    }
}

proc diode_pdn::check {phase} {
    set block [ord::get_db_block]
    set dbu [$block getDbUnitsPerMicron]
    if {![info exists ::env(DIODE_CELL)]} {error "DIODE_PDN: DIODE_CELL is not set"}
    lassign [split $::env(DIODE_CELL) /] master pin
    set violations 0
    set count 0
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getName] ne $master} {continue}
        incr count
        set iterm [$inst findITerm $pin]
        if {$iterm eq "NULL"} {error "DIODE_PDN: missing diode input $pin on [$inst getName]"}
        # The diode's Metal1 terminal needs a Metal2 access landing. Project
        # its placed terminal box into the Metal2 keepout envelope.
        set box [coords [$iterm getBBox]]
        foreach pg [rectangles] {
            if {[overlaps $box $pg]} {
                incr violations
                puts "DIODE_PDN: unsafe [$inst getName]/$pin pin_box_dbu=$box power_keepout_dbu=$pg phase=$phase"
                break
            }
        }
    }
    puts "DIODE_PDN: checked $count diodes at $phase; unsafe=$violations"
    if {$violations} {error "DIODE_PDN: $violations diode access pins overlap Metal2 power keepouts"}
}
