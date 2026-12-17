# Post-route timing / max-slew / max-cap ECO, one round.
#
# The flow's resizer estimates wire RC from the tech LEF, which on gf180mcuD
# is ~2.1-2.7x low on capacitance against RCX (jobs 10256/10257). So every
# repair pass targets about 40% of the real wire load: post-CTS repair ended
# at -0.1 ns in max_ss, signoff on the routed design said -12.2 ns, and slew
# went from 2 violations to ~290. This round repairs the routed design against
# a calibrated estimate instead:
#
#   load routed odb (all STA corners) -> wire C x ECO_KC_<corner>
#   -> global_route -start_incremental (loads the stored guides, ~1 s)
#   -> estimate_parasitics -global_routing
#   -> repair_design (slew/cap/fanout, which buffers clk_en) -> repair_timing
#      -setup -> repair_timing -hold
#   -> detailed_placement -> global_route -end_incremental
#   -> refill -> detailed_route (reroutes only the nets that changed)
#
# Environment (see also eco_common.tcl):
#   ECO_IN_ODB, ECO_OUT_DIR, ECO_TCL_DIR
#   ECO_KC_<corner>       wire-cap scale per corner (default 1.0)
#   ECO_SLEW_MARGIN       repair_design -slew_margin, % (default 20)
#   ECO_CAP_MARGIN        repair_design -cap_margin, % (default 20)
#   ECO_SETUP_MARGIN      repair_timing -setup_margin, ns (default 0)
#   ECO_HOLD_MARGIN       repair_timing -hold_margin, ns (default 0.3, as the flow)
#   ECO_SETUP_BUF_PCT     repair_timing -setup -max_buffer_percent (default 20)
#   ECO_HOLD_BUF_PCT      repair_timing -hold -max_buffer_percent (default 20)
#   ECO_HOLD_ONLY         1: repair hold only, preserving setup headroom
#   ECO_USE_SPEF          1: load ECO_SPEF_<corner> after the route estimate
#   ECO_SPEF_<corner>     extracted parasitics matching ECO_IN_ODB
#   ECO_SKIP_SETUP        1: slew/cap/hold only
#   ECO_PARASITICS        global_routing (default) | placement
#   ECO_DPL_FLAGS         extra detailed_placement flags (-incremental ...)
#   ECO_SPLIT_CLOCK_NETS  clock nets to split by x (ECO_SPLIT_GROUPS, ECO_SPLIT_BUF)
#   ECO_DRT_ITERS         detailed_route -droute_end_iter (default 32)
#   ECO_KEEPOUT_X_UM      Metal2 blockage columns while rerouting (as antenna_eco)
#   ECO_BLOCK_M2_STRIPES  0: don't block the Metal2 PDN stripes while rerouting
#   ECO_FILL_CELLS        filler patterns (as antenna_eco)
#   ECO_PROBE_PINS        pins whose slew is reported (default: the reset ICG's E)

source $::env(ECO_TCL_DIR)/eco_common.tcl

set in_odb   $::env(ECO_IN_ODB)
set out_dir  $::env(ECO_OUT_DIR)
set corners  [env_or ECO_CORNERS "nom_tt_025C_3v30 min_ff_n40C_3v60 max_ss_125C_3v00"]
set rc_layers [env_or ECO_WIRE_RC_LAYERS "Metal2 Metal3 Metal4"]
set probe_pins [env_or ECO_PROBE_PINS "u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E"]
set fill_pats [env_or ECO_FILL_CELLS "gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*"]
file mkdir $out_dir

eco_load $in_odb $corners
set block [ord::get_db_block]
set db    [ord::get_db]
set dbu   [$block getDbUnitsPerMicron]
set top   [$block getName]

foreach c $corners {
    set kc [env_or ECO_KC_$c 1.0]
    puts "\[ECO\] $c: wire cap x $kc"
    eco_set_rc $c 1.0 $kc $rc_layers
}

# Nets the resizer can't build a global-route tree for (RSZ-0074); timing_eco.sh
# collects them from the log and retries with them left alone.
foreach n [env_or ECO_DONT_TOUCH_NETS ""] {
    puts "\[ECO\] dont_touch net $n"
    set_dont_touch [get_nets $n]
}

# Fillers out before any parasitics exist: repair needs the space, and
# removing them after estimate_parasitics -global_routing leaves the estimator
# inconsistent (EST-0104, job 10258). Refilled after detailed_placement.
remove_fillers

source $::env(ECO_TCL_DIR)/grt_setup.tcl
# ECO_FULL_GRT=1: fresh global route first. Needed on an odb an earlier ECO
# round wrote: its stored guides can miss a pin after detailed_placement moved
# cells, and repair_design then stops with RSZ-0074 "found route to 6 pins,
# expected 7" (job 10261). The flow's own odb is fine with the stored guides.
if { [env_or ECO_FULL_GRT 0] } {
    global_route -congestion_iterations 50 -allow_congestion
}
global_route -start_incremental -allow_congestion
# ECO_SPLIT_CLOCK_NETS: clock nets whose sinks are too far apart for one
# driver (repair_design leaves clock nets alone). Each net's loads are split
# by x into ECO_SPLIT_GROUPS groups; each group gets its own ECO_SPLIT_BUF,
# driven from the original net and placed at the group's pin centroid (then
# legalised with everything else). Job 10270: clkbuf_leaf_16 (clkbuf_16)
# drove four SRAM CLK pins ~1 mm apart, 1.42 pF, 3.87 ns slew in max_ss.
# Done after -start_incremental, so the incremental router sees the new nets.
proc eco_split_clock_net {netname groups bufname} {
    set block [ord::get_db_block]
    set db [ord::get_db]
    set net [$block findNet $netname]
    if { $net eq "NULL" } { puts "\[ECO\] split: no net $netname"; return }
    set master [$db findMaster $bufname]
    if { $master eq "NULL" } { puts "\[ECO\] split: no master $bufname"; return }
    set loads {}
    foreach it [$net getITerms] {
        if { [$it isOutputSignal] } { continue }
        set mt [[$it getMTerm] getSigType]
        if { $mt eq "POWER" || $mt eq "GROUND" } { continue }
        set bb [$it getBBox]
        lappend loads [list [expr {([$bb xMin] + [$bb xMax]) / 2}] [expr {([$bb yMin] + [$bb yMax]) / 2}] $it]
    }
    set loads [lsort -integer -index 0 $loads]
    set n [llength $loads]
    if { $n < $groups } { puts "\[ECO\] split: $netname has $n loads"; return }
    set per [expr {int(ceil($n / double($groups)))}]
    for {set g 0} {$g < $groups} {incr g} {
        set grp [lrange $loads [expr {$g * $per}] [expr {($g + 1) * $per - 1}]]
        if { [llength $grp] == 0 } { continue }
        set sx 0; set sy 0
        foreach l $grp { incr sx [lindex $l 0]; incr sy [lindex $l 1] }
        set cx [expr {$sx / [llength $grp]}]; set cy [expr {$sy / [llength $grp]}]
        set base "eco_clksplit_${g}_[string map {. _ / _ [ _ ] _} $netname]"
        set inst [odb::dbInst_create $block $master $base]
        $inst setLocation $cx $cy
        $inst setPlacementStatus PLACED
        set newnet [odb::dbNet_create $block "${base}_net"]
        $newnet setSigType CLOCK
        foreach l $grp {
            set it [lindex $l 2]
            $it disconnect
            $it connect $newnet
        }
        [$inst findITerm I] connect $net
        [$inst findITerm Z] connect $newnet
        puts "\[ECO\] split: $netname group $g: [llength $grp] loads -> $base at ([expr {$cx / double([$block getDbUnitsPerMicron])}], [expr {$cy / double([$block getDbUnitsPerMicron])}]) um"
    }
}

foreach n [env_or ECO_SPLIT_CLOCK_NETS ""] {
    eco_split_clock_net $n [env_or ECO_SPLIT_GROUPS 2] [env_or ECO_SPLIT_BUF gf180mcu_fd_sc_mcu7t5v0__clkbuf_8]
}

# ECO_PARASITICS=placement: Steiner-tree estimate instead of the global routes.
# On an odb an earlier ECO round wrote, repair_design with the global-route
# estimate stops on RSZ-0074 for round-1 buffers, whatever the retry or a full
# fresh global route (jobs 10261-10263); the placement estimate builds no
# route tree. It reads long detoured nets lower, so pair it with wider
# slew/cap margins.
set est_src [env_or ECO_PARASITICS global_routing]
puts "\[ECO\] parasitics estimate: $est_src"
estimate_parasitics -$est_src

# Seed timing repair from measured routed parasitics when available. The
# route estimator remains configured for nets changed by the resizer.
if { [env_or ECO_USE_SPEF 0] } {
    foreach c $corners {
        set spef [env_or ECO_SPEF_$c ""]
        if { $spef eq "" || ![file exists $spef] } {
            error "ECO_USE_SPEF requires an extracted SPEF for $c"
        }
        puts "\[ECO\] loading extracted parasitics for $c: $spef"
        read_spef -corner $c $spef
    }
}

proc probe_slews {tag} {
    global probe_pins
    foreach p $probe_pins {
        if { [catch { report_slews [get_pins $p] } e] } { puts "\[ECO\] $tag report_slews $p: $e" }
    }
}

eco_snapshot est_before $corners
probe_slews est_before
set n_inst_before [llength [$block getInsts]]

set hold_only [env_or ECO_HOLD_ONLY 0]
if { !$hold_only } {
    repair_design -verbose \
        -slew_margin [env_or ECO_SLEW_MARGIN 20] \
        -cap_margin  [env_or ECO_CAP_MARGIN 20]
    probe_slews after_repair_design
} else {
    puts "\[ECO\] hold-only mode: skipping design and setup repair"
}

if { !$hold_only && ![env_or ECO_SKIP_SETUP 0] } {
    # -skip_buffer_removal: UnbufferMove merges two nets, which the incremental
    # global router can't follow (GRT-0013 "not present in FastRouteCore
    # structures when trying to merge", job 10259).
    repair_timing -verbose -setup -skip_buffer_removal \
        -setup_margin [env_or ECO_SETUP_MARGIN 0] \
        -max_buffer_percent [env_or ECO_SETUP_BUF_PCT 20]
}
repair_timing -verbose -hold \
    -setup_margin [env_or ECO_SETUP_MARGIN 0] \
    -hold_margin [env_or ECO_HOLD_MARGIN 0.3] \
    -max_buffer_percent [env_or ECO_HOLD_BUF_PCT 20]

eco_snapshot est_after $corners
probe_slews est_after

# Legalise what the resizer added or upsized; flow limits (PL_MAX_DISPLACEMENT).
# ECO_DPL_FLAGS (e.g. "-incremental -use_diamond_legalizer"): legalise only
# what the resizer added or moved. The default negotiation legaliser moved
# 68k cells in job 10260 and turned every ECO into a full reroute; in job
# 10280 that reroute stopped at 129 Metal2 DRC after 32 iterations.
if { [env_or ECO_SAVE_PRE_DPL 0] } {
    write_db $out_dir/pre_legalize.odb
}
detailed_placement -max_displacement {800 500} {*}[env_or ECO_DPL_FLAGS ""]
check_placement -verbose
global_route -end_incremental -allow_congestion
puts "\[ECO\] instances: $n_inst_before -> [llength [$block getInsts]] (fillers removed)"

# Fillers first, then global_connect, so the new fillers get VDD/VSS too
# (job 10269: two unconnected fillcaps failed LVS).
filler_placement $fill_pats
global_connect

# Temporary Metal2 blockages over the keepout columns while rerouting, as in
# antenna_eco.tcl (PDN intermediate stripes that late reroutes shorted to).
set obs [eco_m2_reroute_obstructions $block [env_or ECO_KEEPOUT_X_UM ""]]

detailed_route -droute_end_iter [env_or ECO_DRT_ITERS 32] -or_seed 42 -verbose 1 \
    -output_drc $out_dir/$top.drc

foreach o $obs { odb::dbObstruction_destroy $o }

puts "\[ECO\] post-ECO antenna check:"
check_antennas -verbose

write_db      $out_dir/$top.odb
write_def     $out_dir/$top.def
write_verilog $out_dir/$top.nl.v
puts "\[ECO\] wrote $out_dir/$top.{odb,def,nl.v,drc}"
