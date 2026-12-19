# Copyright 2025 LibreLane Contributors
#
# Adapted from OpenLane
#
# Copyright 2020-2022 Efabless Corporation
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
source $::env(SCRIPTS_DIR)/openroad/common/set_global_connections.tcl
set_global_connections

# ---------------------------------------------------------------------------
# Layer stack for picorv32_hello_top
#
# gf180mcu_ocd_ip_sram__sram1024x8m8wm1 obstructs Metal1, Metal2 and Metal3
# across its entire interior (3.0 .. 298.3 x 3.0 .. 512.81) and exposes VDD /
# VSS only on a ~3um Metal3 perimeter frame. Metal4 is unobstructed, so it is
# the only layer that can carry power over the macro, and Metal3 is the only
# layer that can receive it -- that part is fixed by the SRAM's own LEF and
# does not depend on PDN_HORIZONTAL_LAYER below.
#
# Structure:
#
#   Metal5   general mesh horizontal straps (PDN_HORIZONTAL_LAYER) -- was
#            reserved for the parent's core ring; now carries our own mesh.
#            See the "Metal5 ownership" note above this file's call site.
#   Metal4   vertical straps, full die height, cross the SRAMs
#   Metal3   SPARSE rung stripes only (pdn_rung_pitch below, much coarser than
#            the old full-density mesh), plus the SRAM's own exposed pin tabs
#            (sram_grid connect, hardcoded to Metal3 regardless of
#            PDN_HORIZONTAL_LAYER -- see below). Existing only to give
#            Metal2-Metal4 a reliable connection, not to carry current
#            itself -- see the note on why below.
#   Metal2   vertical straps, coincident with Metal4, trimmed at the SRAMs
#   Metal1   followpin rails on the std cell VDD/VSS pins
#
# Why the Metal3 rungs exist at all (learned the hard way): an earlier
# version of this file dropped the Metal3 mesh entirely and connected
# Metal2 straight to Metal4 with a single add_pdn_connect. Metal2 and
# Metal4 are BOTH vertical (parallel, not crossing), so pdngen has no
# well-defined intersection point to drop a real via at -- it tried to
# via-stack through Metal3 anyway and produced degenerate, functionally
# disconnected slivers (0.01um wide) instead of real vias. This was masked
# at some die sizes (the two paths were redundant with a full Metal3 mesh)
# and surfaced as 1524 real PSM-0069 connectivity violations at others
# (1310x1150) the moment the full mesh was removed -- see TRIAL_NOTES.md.
# Metal3 (horizontal) crossing Metal2/Metal4 (vertical) is a real
# perpendicular intersection, which pdngen handles reliably. Keeping a few
# sparse Metal3 rungs restores that reliability without reinstating the
# full-density mesh that caused the original routing congestion.
#
# Every add_pdn_connect below joins layers that pdngen can via-stack at
# overlapping stripe locations (adjacent layers get a single via; Metal3
# rungs crossing Metal2/Metal4 are true perpendicular intersections).
#
# If the strap layers change, sram_grid stops connecting and the SRAM power
# floats silently. Fail loudly instead.
# ---------------------------------------------------------------------------
if { $::env(PDN_VERTICAL_LAYER) != "Metal4" } {
    throw APPLICATION "sram_grid requires Metal4 vertical straps (SRAM obstructs Metal1-Metal3), got $::env(PDN_VERTICAL_LAYER)."
}
if { $::env(PDN_RAIL_LAYER) != "Metal1" } {
    throw APPLICATION "gf180mcu_fd_sc_mcu7t5v0 exposes VDD/VSS on Metal1, got $::env(PDN_RAIL_LAYER)."
}

# Intermediate vertical layer bridging the Metal1 rails up to the Metal4 straps.
set pdn_intermediate_layer "Metal2"

set secondary []
foreach vdd $::env(VDD_NETS) gnd $::env(GND_NETS) {
    if { $vdd != $::env(VDD_NET)} {
        lappend secondary $vdd

        set db_net [[ord::get_db_block] findNet $vdd]
        if {$db_net == "NULL"} {
            set net [odb::dbNet_create [ord::get_db_block] $vdd]
            $net setSpecial
            $net setSigType "POWER"
        }
    }

    if { $gnd != $::env(GND_NET)} {
        lappend secondary $gnd

        set db_net [[ord::get_db_block] findNet $gnd]
        if {$db_net == "NULL"} {
            set net [odb::dbNet_create [ord::get_db_block] $gnd]
            $net setSpecial
            $net setSigType "GROUND"
        }
    }
}

set_voltage_domain -name CORE -power $::env(VDD_NET) -ground $::env(GND_NET) \
    -secondary_power $secondary



if { $::env(PDN_MULTILAYER) == 1 } {

    set arg_list [list]
    if { $::env(PDN_ENABLE_PINS) } {
        lappend arg_list -pins "$::env(PDN_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"
    }

    define_pdn_grid \
        -name stdcell_grid \
        -starts_with POWER \
        -voltage_domain CORE \
        {*}$arg_list

    set arg_list [list]
    append_if_equals arg_list PDN_EXTEND_TO "core_ring" -extend_to_core_ring
    append_if_equals arg_list PDN_EXTEND_TO "boundary" -extend_to_boundary

    # Top vertical straps. These cross the SRAMs (Metal4 is unobstructed) and
    # are what the parent vias down onto.
    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_VERTICAL_LAYER) \
        -width $::env(PDN_VWIDTH) \
        -pitch $::env(PDN_VPITCH) \
        -offset $::env(PDN_VOFFSET) \
        -spacing $::env(PDN_VSPACING) \
        -starts_with POWER \
        {*}$arg_list

    # Horizontal mesh. Trimmed where the SRAMs obstruct Metal3.
    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_HORIZONTAL_LAYER) \
        -width $::env(PDN_HWIDTH) \
        -pitch $::env(PDN_HPITCH) \
        -offset $::env(PDN_HOFFSET) \
        -spacing $::env(PDN_HSPACING) \
        -starts_with POWER \
        {*}$arg_list

    # Supply-entry straps (issue #57). PDN_ENTRY_STRAPS = {net centre_y width ...}:
    # one horizontal strap per entry on PDN_HORIZONTAL_LAYER over the west supply
    # fingers, so current leaves the ring at the finger and spreads straight
    # into the core grid. PDN_EXTRA_VSTRAPS = {net centre_x width ...}: one
    # full-height strap each on PDN_VERTICAL_LAYER, for the columns that carry
    # the entry current north. Both stop at the core ring (no new edge pins),
    # and each strap's edges are snapped to the phase of the regular straps on
    # that layer (constraint 1 in config_ace_hz.yaml: 0.90 um on Metal5,
    # 0.56 um on Metal4, the GF180 track pitches), so the requested centre
    # moves by at most half a track.
    set um [[ord::get_db_tech] getDbUnitsPerMicron]
    set core [[ord::get_db_block] getCoreArea]
    proc ::pdn_snap_offset {centre w edge0 track} {
        # offset (from the core edge) of a strap of width w whose low edge is
        # edge0 + n * track, nearest to the requested centre
        set n [expr {round(($centre - $w / 2.0 - $edge0) / $track)}]
        return [expr {$edge0 + $n * $track + $w / 2.0}]
    }
    set extra_args [list -extend_to_core_ring]
    if { [info exists ::env(PDN_ENTRY_STRAPS)] } {
        set core_lly [expr {[$core yMin] / double($um)}]
        set e0 [expr {$::env(PDN_HOFFSET) - $::env(PDN_HWIDTH) / 2.0}]
        foreach {net cy w} $::env(PDN_ENTRY_STRAPS) {
            add_pdn_stripe \
                -grid stdcell_grid \
                -layer $::env(PDN_HORIZONTAL_LAYER) \
                -width $w \
                -pitch 1000 \
                -offset [::pdn_snap_offset [expr {$cy - $core_lly}] $w $e0 0.90] \
                -number_of_straps 1 \
                -nets $net \
                {*}$extra_args
        }
    }
    if { [info exists ::env(PDN_EXTRA_VSTRAPS)] } {
        set core_llx [expr {[$core xMin] / double($um)}]
        set e0 [expr {$::env(PDN_VOFFSET) - $::env(PDN_VWIDTH) / 2.0}]
        foreach {net cx w} $::env(PDN_EXTRA_VSTRAPS) {
            add_pdn_stripe \
                -grid stdcell_grid \
                -layer $::env(PDN_VERTICAL_LAYER) \
                -width $w \
                -pitch 2000 \
                -offset [::pdn_snap_offset [expr {$cx - $core_llx}] $w $e0 0.56] \
                -number_of_straps 1 \
                -nets $net \
                {*}$extra_args
        }
    }

    # Intermediate vertical stripes, coincident in x with the Metal4 straps
    # (same pitch, offset and spacing). Metal2 is vertical-preferred in
    # gf180mcu, so these are in-direction. Trimmed at the SRAMs, which is
    # harmless -- sram_grid bridges the macro band on Metal4.
    #
    # Cost: PDN_VWIDTH every PDN_VPITCH of Metal2, ~7% of the layer.
    #
    # NOTE: deliberately NO {*}$arg_list here, i.e. no -extend_to_boundary --
    # same reasoning as the Metal3 rungs below, but this one is the harder
    # failure, so it is worth spelling out.
    #
    # THE NORTH/SOUTH I/O PINS ARE ON METAL2. Odb.CustomIOPlacement puts every
    # N and S pin on the vertical routing layer, which in this stack is Metal2:
    # a 1.12 x 1.12um square centred 0.28um in from the die edge (DEF: "+ LAYER
    # Metal2 ( -560 -560 ) ( 560 560 ) + PLACED ( x 560 ) N", 2000 DBU/um).
    # core_lly is 15.68, so those pins sit 15.4um OUTSIDE the core, in a band no
    # stdcell_grid stripe has any reason to enter.
    #
    # With -extend_to_boundary set, these Metal2 straps ran the full die height
    # (y 0..1100) and swept straight through that band. Any pin whose x fell
    # within PDN_VWIDTH/2 = 2.52um of a strap centre was then physically
    # overlapping a power strap -- a dead short from a functional output to VDD.
    # Job 4850 lost LVS to exactly that, 3 pins on the south edge:
    #
    #   gpio_15_IE  x= 381.08  VDD strap 381.08..386.12  (pin on the edge)
    #   gpio_10_CS  x= 923.16  VDD strap 922.04..927.08
    #   gpio_6_CS   x=1465.24  VDD strap 1463.00..1468.04
    #
    # netgen reported them as "(no pin, node is VDD)" against the extracted
    # layout, net count 18083 vs 18086, "Top level cell failed pin matching",
    # 7 LVS errors. NOTHING EARLIER IN THE FLOW CATCHES THIS: the pin shape is a
    # fixed terminal, not something detailed routing places, so DRT routes
    # around the strap (gpio_6_CS got a Metal3 jog off the pin to escape)
    # and reports route DRC 0. Magic is the first step that sees the geometry.
    #
    # Do not "fix" this by nudging pins instead. IO_PIN_ORDER_CFG assigns edges
    # and order, not coordinates -- the placer distributes within an edge, so
    # which pins collide is a function of pin COUNT, and any port-list change
    # reshuffles the whole edge onto a fresh set of straps.
    #
    # Metal2 loses nothing by stopping at the core: it is a bridge from the
    # Metal1 rails up to the Metal3 rungs (see the note above), it carries no
    # current out of the core, and it is not a pin layer -- PDN_ENABLE_PINS
    # hands the parent "$PDN_VERTICAL_LAYER $PDN_HORIZONTAL_LAYER", i.e. Metal4
    # and Metal5, and those two keep -extend_to_boundary. This also gives DRT
    # the whole 15.68um I/O band on Metal2 back for pin escapes.
    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $pdn_intermediate_layer \
        -width $::env(PDN_VWIDTH) \
        -pitch $::env(PDN_VPITCH) \
        -offset $::env(PDN_VOFFSET) \
        -spacing $::env(PDN_VSPACING) \
        -starts_with POWER

    # Sparse Metal3 rungs. Real perpendicular crossings with the Metal2 and
    # Metal4 vertical stripes -- see the "why the Metal3 rungs exist" note
    # above. pdn_rung_pitch is hardcoded here rather than a config variable:
    # LibreLane validates config.yaml keys against a fixed schema and
    # rejects unrecognized ones outright, and this is an internal
    # implementation detail, not something a run needs to tune per-die-size.
    # Intentionally much coarser than PDN_HPITCH/PDN_VPITCH (130): this
    # layer exists to make Metal2-Metal4 vias reliable, not to carry
    # general current, so it should stay a small fraction of Metal3's
    # routing resource. Trimmed where the SRAMs obstruct Metal3, same as
    # the old full mesh.
    #
    # These do NOT reuse PDN_HWIDTH / PDN_HOFFSET: those are whole numbers of
    # 0.90um Metal5 tracks, and Metal3 is on the 0.56um grid like Metal2 and
    # Metal4. Using them here would put every Metal3 rung edge off-grid, which
    # is the exact defect that produced the Metal2 spacing violations at the
    # old 180um pitch (see the Straps note in config.yaml). All four numbers
    # below are 0.56um multiples, and the offset puts the rung edges on the same
    # 0.14 residue the vertical straps use:
    #   core_lly + 14.98 - 5.04/2 = 15.68 + 12.46 = 28.14 ; 28.14 % 0.56 = 0.14
    #
    # This 14.98 is a Y offset measured from core_lly and is NOT coupled to
    # PDN_VOFFSET, which is an X offset for the vertical straps and is now 16.24.
    # They shared a value historically; do not "resync" them. core_lly is 15.68
    # on both the portrait and landscape floorplans, so this number survives the
    # reshape untouched.
    set pdn_rung_layer "Metal3"
    set pdn_rung_width 5.04                  ;#   9 x 0.56, matches PDN_VWIDTH
    set pdn_rung_pitch 299.04                ;# 534 x 0.56
    set pdn_rung_offset 14.98                ;# stripe centre, as PDN_VOFFSET
    set pdn_rung_spacing [expr {$pdn_rung_pitch / 2 - $pdn_rung_width}] ;# 258 x 0.56
    #
    # NOTE: deliberately NO {*}$arg_list here, i.e. no -extend_to_boundary.
    #
    # The grid-alignment reasoning above constrains the rungs' Y edges, which is
    # the dimension a horizontal stripe's own spacing depends on. Nothing
    # constrains their X endpoints -- those come from -extend_to_boundary and
    # from wherever the SRAM Metal3 obstruction happens to trim them. With
    # -extend_to_boundary set, the trimmed rungs left orphan fragments running
    # from x=1013.60 out to the die edge at x=1100.00, past core_urx (1093.12):
    #
    #   NEW Metal3 10080 + SHAPE STRIPE ( 2027200 1855560 ) ( 2200000 1855560 )
    #
    # 1013.60 is 1810 x 0.56 exactly -- residue 0.00, the phase constraint 1 in
    # config.yaml calls out as illegal ("both neighbouring tracks would be
    # 0.14um away"). Signal nets on the track immediately west sat 0.14um from
    # the via enclosures stacking down off those ends, giving 17 permanently
    # unroutable Metal2 spacing violations and the detailed-routing plateau.
    #
    # These rungs exist only to give Metal2-Metal4 a real perpendicular
    # crossing inside the core (see the note above); they carry no current and
    # gain nothing from reaching the die boundary. See TRIAL_NOTES.md Session 5.
    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $pdn_rung_layer \
        -width $pdn_rung_width \
        -pitch $pdn_rung_pitch \
        -offset $pdn_rung_offset \
        -spacing $pdn_rung_spacing \
        -starts_with POWER

    # Metal4-Metal5: adjacent, single Via4. The top of the general mesh.
    add_pdn_connect \
        -grid stdcell_grid \
        -layers "$::env(PDN_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"

    # Metal2-Metal3(rung) and Metal3(rung)-Metal4: the real rail-to-grid
    # bridge, via true perpendicular crossings rather than the fragile
    # same-direction Metal2-Metal4 direct connect this file used to have.
    add_pdn_connect \
        -grid stdcell_grid \
        -layers "$pdn_intermediate_layer $pdn_rung_layer"

    add_pdn_connect \
        -grid stdcell_grid \
        -layers "$pdn_rung_layer $::env(PDN_VERTICAL_LAYER)"
} else {

    throw APPLICATION "picorv32_hello_top requires PDN_MULTILAYER: the SRAM needs a Metal3/Metal4 bridge."
}

# Standard cell rails.
#
# gf180mcu_fd_sc_mcu7t5v0 exposes VDD / VSS on Metal1 (no li1-style layer),
# so PDN_RAIL_LAYER must be Metal1. The rails connect up to the Metal2
# intermediate stripes -- one Via1, not a three-cut stack.
if { $::env(PDN_ENABLE_RAILS) == 1 } {
    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_RAIL_LAYER) \
        -width $::env(PDN_RAIL_WIDTH) \
        -followpins

    add_pdn_connect \
        -grid stdcell_grid \
        -layers "$::env(PDN_RAIL_LAYER) $pdn_intermediate_layer"
}


# Core ring.
#
# NOTE: picorv32_hello_top sets PDN_CORE_RING: false. This macro integrates
# hierarchically rather than standing alone with its own ring. Historically
# that also meant leaving Metal5 untouched for the parent's straps; as of
# the general mesh moving to Metal5 (PDN_HORIZONTAL_LAYER), that reservation
# is no longer automatic -- Metal5 ownership between this macro and its
# parent needs to be coordinated explicitly, not assumed from this setting.
# A core ring would only be needed for the "ring" integration method, or at
# chip top where it bonds to the padframe. Block retained for upstream diffs.
if { $::env(PDN_CORE_RING) == 1 } {
    if { $::env(PDN_MULTILAYER) == 1 } {
        set arg_list [list]
        append_if_flag arg_list PDN_CORE_RING_ALLOW_OUT_OF_DIE -allow_out_of_die
        append_if_flag arg_list PDN_CORE_RING_CONNECT_TO_PADS -connect_to_pads
        append_if_equals arg_list PDN_EXTEND_TO "boundary" -extend_to_boundary

        set pdn_core_vertical_layer $::env(PDN_VERTICAL_LAYER)
        set pdn_core_horizontal_layer $::env(PDN_HORIZONTAL_LAYER)

        if { [info exists ::env(PDN_CORE_VERTICAL_LAYER)] } {
            set pdn_core_vertical_layer $::env(PDN_CORE_VERTICAL_LAYER)
        }

        if { [info exists ::env(PDN_CORE_HORIZONTAL_LAYER)] } {
            set pdn_core_horizontal_layer $::env(PDN_CORE_HORIZONTAL_LAYER)
        }

        add_pdn_ring \
            -grid stdcell_grid \
            -layers "$pdn_core_vertical_layer $pdn_core_horizontal_layer" \
            -widths "$::env(PDN_CORE_RING_VWIDTH) $::env(PDN_CORE_RING_HWIDTH)" \
            -spacings "$::env(PDN_CORE_RING_VSPACING) $::env(PDN_CORE_RING_HSPACING)" \
            -core_offsets "$::env(PDN_CORE_RING_VOFFSET) $::env(PDN_CORE_RING_HOFFSET)" \
            {*}$arg_list

        if { [info exists ::env(PDN_CORE_VERTICAL_LAYER)] } {
            add_pdn_connect \
                -grid stdcell_grid \
                -layers "$::env(PDN_CORE_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"
        }

        if { [info exists ::env(PDN_CORE_HORIZONTAL_LAYER)] } {
            add_pdn_connect \
                -grid stdcell_grid \
                -layers "$::env(PDN_CORE_HORIZONTAL_LAYER) $::env(PDN_VERTICAL_LAYER)"
        }

        if { [info exists ::env(PDN_CORE_VERTICAL_LAYER)] && [info exists ::env(PDN_CORE_HORIZONTAL_LAYER)] } {
            add_pdn_connect \
                -grid stdcell_grid \
                -layers "$::env(PDN_CORE_VERTICAL_LAYER) $::env(PDN_CORE_HORIZONTAL_LAYER)"
        }

    } else {
        throw APPLICATION "PDN_CORE_RING cannot be used when PDN_MULTILAYER is set to false."
    }
}

# ---------------------------------------------------------------------------
# SRAM macro grid
#
# Four instances of gf180mcu_ocd_ip_sram__sram1024x8m8wm1, in a 2x2 block in
# the bottom-right of the die, orientation S.
#
# Matched by -cells rather than -instances: Yosys escapes the generate-block
# indices, so the DB names contain literal backslashes
# (u_ram_ss.gen_macro_ram.gen_sram\[0\].u_wrapper.u_sram_macro). These are the
# only block masters in the design, so matching on the master is equally
# precise and does not break when names change.
#
# No add_pdn_stripe here on purpose: the Metal4 straps from stdcell_grid
# already run the full die height and pass over every macro. This grid tells
# pdn to drop Via3 wherever a Metal4 stripe of net N overlaps a Metal3 power
# pin of the same net N. A Metal4 VDD stripe crossing a Metal3 VSS tab is
# harmless -- different layers, no via, no short.
#
# The Metal3 here is hardcoded, NOT $::env(PDN_HORIZONTAL_LAYER): the SRAM's
# power pins are physically drawn on Metal3 in its own LEF, regardless of
# which layer the general stdcell_grid mesh uses for its horizontal straps.
# Decoupled so PDN_HORIZONTAL_LAYER can be Metal5 without breaking this tap.
#
# WARNING: vias only form where a Metal4 stripe physically crosses a Metal3
# pin tab, and the tabs are NOT uniformly distributed. The dense, reliable
# ones are the two vertical bands in the 3um frame at the macro's own x=0..3
# and x=298.3..301.3, which carry VDD and VSS in alternating y slices for the
# full height. The top and bottom tab rows are sparse by comparison -- the
# VSS row in particular has a ~36.6um hole -- so a stripe that crosses the
# macro interior instead of a frame band can produce zero vias: at the old
# 180um pitch the right-hand macros had no VSS tap at all.
#
# PDN_VPITCH and the macro x-coordinates in config.yaml are chosen together so
# that a VSS stripe lands on every macro's west band and a VDD stripe on its
# east band (constraint 3 in that file's Straps section). Re-verify after ANY
# change to either, with:
#   check_power_grid -net VDD
#   check_power_grid -net VSS
# ---------------------------------------------------------------------------
define_pdn_grid \
    -macro \
    -name sram_grid \
    -cells "gf180mcu_ocd_ip_sram__sram1024x8m8wm1" \
    -starts_with POWER \
    -halo "$::env(PDN_HORIZONTAL_HALO) $::env(PDN_VERTICAL_HALO)"

add_pdn_connect \
    -grid sram_grid \
    -layers "Metal3 $::env(PDN_VERTICAL_LAYER)"
