# Estimate-vs-routed correlation probe, one corner (as the signoff STA runs).
#
# Times the routed design twice: (a) with the RCX SPEF the flow signed off on,
# (b) with the parasitic estimate the resizer uses (global-route based, wire RC
# from set_layer_rc/set_wire_rc), across a grid of R and C scale factors.
# The grid point whose estimate best matches RCX is the per-corner LAYERS_RC
# derate the resizer is missing: LibreLane sets no LAYERS_RC for gf180mcuD,
# so every corner is estimated with the tech-LEF RC while max_ss signs off on
# the .max RCX rules (10240/10249: post-CTS repair -0.1 ns, routed -12.2 ns).
#
# Environment:
#   ECO_IN_ODB     routed design (final/odb)
#   ECO_SDC        resolved SDC (final/sdc)
#   ECO_SPEF       RCX SPEF for this corner
#   ECO_LIBS       liberty files for this corner (space separated)
#   ECO_CORNER     corner name (default max_ss_125C_3v00)
#   ECO_OUT_DIR    reports go here
#   ECO_ENDPOINTS  endpoints to compare per grid point (default 150)
#   ECO_KR, ECO_KC R and C scale factors to sweep (Tcl lists)
#   ECO_PROBE_NETS nets whose driver slew is reported (default: clk_en)

proc env_or {name default} {
    if { [info exists ::env($name)] && $::env($name) ne "" } { return $::env($name) }
    return $default
}

set corner   [env_or ECO_CORNER max_ss_125C_3v00]
set out_dir  $::env(ECO_OUT_DIR)
set n_ep     [env_or ECO_ENDPOINTS 150]
set krs      [env_or ECO_KR "1.0 1.25 1.5 2.0"]
set kcs      [env_or ECO_KC "1.0 1.15 1.3 1.5"]
set rc_layers [env_or ECO_WIRE_RC_LAYERS "Metal2 Metal3 Metal4"]
set probe_pins [env_or ECO_PROBE_PINS "u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E"]
file mkdir $out_dir

define_corners $corner
foreach lib $::env(ECO_LIBS) { read_liberty -corner $corner $lib }
read_db $::env(ECO_IN_ODB)
read_sdc $::env(ECO_SDC)
# The resolved SDC drops set_max_capacitance; the source SDC sets it from
# MAX_CAPACITANCE_CONSTRAINT (0.2 in config_ace_hz.yaml).
set_max_capacitance [env_or ECO_MAX_CAP 0.2] [current_design]
set_propagated_clock [all_clocks]

set block [ord::get_db_block]

# One line of numbers per parasitics source, the same metrics as signoff.
proc snapshot {tag} {
    global corner out_dir probe_pins
    set ws  [worst_slack -corner $corner -max]
    set tns [total_negative_slack -corner $corner -max]
    set hws [worst_slack -corner $corner -min]
    set nsl [sta::max_slew_violation_count]
    set ncp [sta::max_capacitance_violation_count]
    puts [format "PROBE %-22s ws %8.3f tns %10.2f hold_ws %7.3f slew_viol %4d cap_viol %4d" \
        $tag $ws $tns $hws $nsl $ncp]
    foreach p $probe_pins {
        if { [catch { report_slews [get_pins $p] } e] } { puts "PROBE $tag report_slews $p failed: $e" }
    }
}

# Slack of a fixed endpoint list, one file per parasitics source.
proc dump_endpoints {tag pins} {
    global out_dir
    set f [open "$out_dir/ep_$tag.tsv" w]
    foreach p $pins {
        set path [lindex [find_timing_paths -to $p -path_delay max -group_path_count 1] 0]
        if { $path eq "" } { continue }
        puts $f "$p\t[format %.4f [$path slack]]"
    }
    close $f
}

# --- (a) RCX: the reference -------------------------------------------------
read_spef -corner $corner $::env(ECO_SPEF)
snapshot rcx
report_check_types -max_slew -max_capacitance -violators -corner $corner > $out_dir/drv_rcx.rpt

set ep_pins [list]
foreach path [find_timing_paths -path_delay max -group_path_count $n_ep -endpoint_path_count 1 -sort_by_slack] {
    lappend ep_pins [get_full_name [$path pin]]
}
puts "PROBE endpoints [llength $ep_pins]"
dump_endpoints rcx $ep_pins
report_checks -path_delay max -group_path_count 1 -fields {slew cap fanout} -digits 3 > $out_dir/worst_rcx.rpt

# --- (b) estimates ----------------------------------------------------------
# Global route exactly as the flow's GRT step (per-layer adjustment 0, so the
# 0.3 default is overridden), then estimate from it like the post-GRT resizer.
source $::env(ECO_TCL_DIR)/grt_setup.tcl
global_route -congestion_iterations 50 -allow_congestion

# Tech-LEF RC per routing layer, which is all the resizer ever sees today.
set lef_rc [dict create]
foreach layer [[ord::get_db_tech] getLayers] {
    if { [$layer getType] ne "ROUTING" } { continue }
    lassign [est::dblayer_wire_rc $layer] r_ohm_m c_f_m
    set r [expr {$r_ohm_m * [sta::unit_scale distance] / [sta::unit_scale resistance]}]
    set c [expr {$c_f_m * [sta::unit_scale distance] / [sta::unit_scale capacitance]}]
    dict set lef_rc [$layer getName] [list $r $c]
    puts [format "PROBE lef_rc %-7s r %.6g c %.6g (lib units per unit distance)" [$layer getName] $r $c]
}

proc apply_rc {kr kc} {
    global lef_rc rc_layers corner
    dict for {name rc} $lef_rc {
        lassign $rc r c
        set_layer_rc -layer $name -corner $corner -resistance [expr {$r * $kr}] -capacitance [expr {$c * $kc}]
    }
    set_wire_rc -signal -layers $rc_layers -corner $corner
    set_wire_rc -clock  -layers $rc_layers -corner $corner
}

# Placement-based estimate at LEF RC: what post-CTS repair_timing optimised to.
apply_rc 1.0 1.0
estimate_parasitics -placement
snapshot "place_r1.00_c1.00"
dump_endpoints "place_r1.00_c1.00" $ep_pins

foreach kr $krs {
    foreach kc $kcs {
        set tag [format "grt_r%.2f_c%.2f" $kr $kc]
        apply_rc $kr $kc
        estimate_parasitics -global_routing
        snapshot $tag
        dump_endpoints $tag $ep_pins
    }
}
puts "PROBE done"
