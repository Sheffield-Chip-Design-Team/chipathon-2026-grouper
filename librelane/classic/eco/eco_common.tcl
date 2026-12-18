# Shared setup for the timing ECO scripts (timing_eco.tcl, rcx_sta.tcl).
#
#   ECO_CORNERS       corner names (default: the three STA_CORNERS)
#   ECO_LIBS_<corner> liberty files for that corner
#   ECO_SDC           resolved SDC (final/sdc of the run)
#   ECO_MAX_CAP       set_max_capacitance; the resolved SDC drops it (0.2)

proc env_or {name default} {
    if { [info exists ::env($name)] && $::env($name) ne "" } { return $::env($name) }
    return $default
}

# Temporary Metal2 routing blockages for a reroute: the KEEPOUT_X_UM columns
# (full die height), plus, unless ECO_BLOCK_M2_STRIPES=0, every Metal2 PDN
# stripe at its own footprint. The stripe boxes come from the db, so partial
# SRAM-grid stripes block only their own y band: a full-height column over
# one blocks the SRAM pins above and below it (#46). Returns the obstructions;
# destroy them after detailed_route.
proc eco_m2_reroute_obstructions {block keepout_um} {
    set dbu [$block getDbUnitsPerMicron]
    set m2  [[[ord::get_db] getTech] findLayer Metal2]
    set die [$block getDieArea]
    set obs [list]
    foreach {a b} $keepout_um {
        lappend obs [odb::dbObstruction_create $block $m2 \
            [expr {round($a * $dbu)}] [$die yMin] [expr {round($b * $dbu)}] [$die yMax]]
    }
    if { [env_or ECO_BLOCK_M2_STRIPES 1] } {
        set n 0
        foreach net [$block getNets] {
            if { [$net getSigType] ni {POWER GROUND} } { continue }
            foreach sw [$net getSWires] {
                foreach sb [$sw getWires] {
                    if { [$sb isVia] } { continue }
                    if { [[$sb getTechLayer] getName] ne "Metal2" } { continue }
                    # stripes only: rails and via landings are short
                    if { [$sb getDY] < 20 * $dbu } { continue }
                    lappend obs [odb::dbObstruction_create $block $m2 \
                        [$sb xMin] [$sb yMin] [$sb xMax] [$sb yMax]]
                    incr n
                }
            }
        }
        puts "\[ECO\] Metal2 blockages over $n PDN stripes"
    }
    return $obs
}

proc eco_load {odb corners} {
    define_corners {*}$corners
    foreach c $corners {
        foreach lib $::env(ECO_LIBS_$c) { read_liberty -corner $c $lib }
    }
    read_db $odb
    read_sdc $::env(ECO_SDC)
    set_max_capacitance [env_or ECO_MAX_CAP 0.2] [current_design]
    set_propagated_clock [all_clocks]
}

# Wire RC per corner: tech-LEF value x scale. LibreLane sets no LAYERS_RC for
# gf180mcuD, so the flow estimates every corner with the LEF RC; RCX on 10249
# measured median wire cap at 2.72x (max), 2.38x (nom), 2.09x (min) of it.
# Resistance scaling did not move slack (job 10256), so R stays at 1.0.
proc eco_set_rc {corner kr kc layers} {
    foreach layer [[ord::get_db_tech] getLayers] {
        if { [$layer getType] ne "ROUTING" } { continue }
        lassign [est::dblayer_wire_rc $layer] r_ohm_m c_f_m
        set r [expr {$r_ohm_m * [sta::unit_scale distance] / [sta::unit_scale resistance]}]
        set c [expr {$c_f_m * [sta::unit_scale distance] / [sta::unit_scale capacitance]}]
        set_layer_rc -layer [$layer getName] -corner $corner \
            -resistance [expr {$r * $kr}] -capacitance [expr {$c * $kc}]
    }
    set_wire_rc -signal -layers $layers -corner $corner
    set_wire_rc -clock  -layers $layers -corner $corner
}

proc eco_count_violators {kind corner} {
    set n 0
    # report_check_types prints; capture through a file (as the flow's reports do).
    set tmp [file join [env_or ECO_OUT_DIR /tmp] .drv_count.$corner.rpt]
    report_check_types $kind -violators -corner $corner > $tmp
    set f [open $tmp]; set rpt [read $f]; close $f; file delete $tmp
    foreach line [split $rpt "\n"] {
        if { [string match "*VIOLATED*" $line] } { incr n }
    }
    return $n
}

# Pin names report_check_types lists as violating.
proc eco_violator_pins {kind corner} {
    set tmp [file join [env_or ECO_OUT_DIR /tmp] .drv_pins.$corner.rpt]
    report_check_types $kind -violators -corner $corner > $tmp
    set f [open $tmp]; set rpt [read $f]; close $f; file delete $tmp
    set pins {}
    foreach line [split $rpt "\n"] {
        if { [string match "*VIOLATED*" $line] } { lappend pins [lindex $line 0] }
    }
    return $pins
}

proc eco_pin_on_clock_net {name} {
    set pin [get_pins -quiet $name]
    if { $pin eq "" } { return 0 }
    set net [get_nets -quiet -of_objects $pin]
    if { $net eq "" } { return 0 }
    if { [catch {set dbnet [sta::sta_to_db_net $net]}] || $dbnet eq "NULL" } { return 0 }
    return [expr {[$dbnet getSigType] eq "CLOCK"}]
}

# Max-cap policy (user decision, 2026-12-14): data nets are held to the SDC's
# design-wide limit (MAX_CAPACITANCE_CONSTRAINT, 0.2 pF); clock-tree nets only
# to the cell library's own output limit (clkbuf_4 1.42 pF ... clkbuf_16
# 5.65 pF in ss), since the flow-wide 0.2 pF is a default, not a cell limit.
# OpenSTA always takes the tighter of the design and library limits, so no SDC
# can relax a clock pin; the split is done here instead: clock violators are
# re-checked with the design limit lifted, which leaves only library limits.
# Returns {data_viol clock_viol_vs_lib}.
proc eco_cap_split {corner} {
    set design_cap [env_or ECO_MAX_CAP 0.2]
    set data 0
    foreach p [eco_violator_pins -max_capacitance $corner] {
        if { ![eco_pin_on_clock_net $p] } { incr data }
    }
    set_max_capacitance 1e6 [current_design]
    set clk 0
    foreach p [eco_violator_pins -max_capacitance $corner] {
        if { [eco_pin_on_clock_net $p] } { incr clk }
    }
    set_max_capacitance $design_cap [current_design]
    return [list $data $clk]
}

# Same metrics as the flow's signoff STA, one line per corner. cap_viol is the
# raw count against the SDC limit (what the flow's checker reports); cap_data
# and cap_clk_lib are the counts under the policy above.
proc eco_snapshot {tag corners} {
    foreach c $corners {
        set ws   [worst_slack -corner $c -max]
        set tns  [total_negative_slack -corner $c -max]
        set hws  [worst_slack -corner $c -min]
        set htns [total_negative_slack -corner $c -min]
        set nsl  [eco_count_violators -max_slew $c]
        set ncp  [eco_count_violators -max_capacitance $c]
        lassign [eco_cap_split $c] ncd ncc
        puts [format "ECOSTA %-10s %-18s setup_ws %8.3f setup_tns %10.2f hold_ws %7.3f hold_tns %8.2f slew_viol %4d cap_viol %4d cap_data %4d cap_clk_lib %4d" \
            $tag $c $ws $tns $hws $htns $nsl $ncp $ncd $ncc]
    }
}
