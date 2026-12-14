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
    set tmp [file join [env_or ECO_OUT_DIR /tmp] .drv_count.rpt]
    report_check_types $kind -violators -corner $corner > $tmp
    set f [open $tmp]; set rpt [read $f]; close $f; file delete $tmp
    foreach line [split $rpt "\n"] {
        if { [string match "*VIOLATED*" $line] } { incr n }
    }
    return $n
}

# Same metrics as the flow's signoff STA, one line per corner.
proc eco_snapshot {tag corners} {
    foreach c $corners {
        set ws   [worst_slack -corner $c -max]
        set tns  [total_negative_slack -corner $c -max]
        set hws  [worst_slack -corner $c -min]
        set htns [total_negative_slack -corner $c -min]
        set nsl  [eco_count_violators -max_slew $c]
        set ncp  [eco_count_violators -max_capacitance $c]
        puts [format "ECOSTA %-10s %-18s setup_ws %8.3f setup_tns %10.2f hold_ws %7.3f hold_tns %8.2f slew_viol %4d cap_viol %4d" \
            $tag $c $ws $tns $hws $htns $nsl $ncp]
    }
}
