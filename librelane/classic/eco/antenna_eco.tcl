# Targeted post-route antenna ECO.
#
# Puts one diode per violating gate pin into the nearest filler slot (filler
# removed, diode placed FIRM in its place, remainder refilled), connects it to
# the net, and lets detailed_route reroute only what changed. Everything else
# keeps its routing. This replaces DRT_ANTENNA_REPAIR_ITERS, whose bulk
# repair_antennas + reroute passes turned clean routes into shorts (jobs 4296,
# 5336, 10239, 10240).
#
# Environment:
#   ECO_IN_ODB       routed (and filled) design, e.g. final/odb/<design>.odb
#   ECO_TARGETS      TSV of "net<TAB>inst/pin" from parse_antenna.py
#   ECO_OUT_DIR      where to write odb/def/nl/drc
#   ECO_MAX_DIST_UM  give up on a pin with no filler slot this close (default 25)
#   ECO_KEEPOUT_X_UM optional "x0 x1 x0 x1 ..." columns (um) where no diode goes,
#                    and which get Metal2 blockages while rerouting (the PDN
#                    intermediate stripes that late reroutes shorted to)
#   ECO_DRT_ITERS    detailed_route -droute_end_iter (default 32, as the flow)
#   ECO_DRY_RUN      1: place and report only, no reroute, nothing written
#   ECO_PWR_MARGIN_UM clearance from Metal2 power shapes (default 0.6)
#   ECO_NAME_PREFIX  diode instance prefix (antenna_eco.sh sets one per round)
#   ECO_BLOCK_M2_STRIPES 0: don't block the Metal2 PDN stripes while rerouting

proc env_or {name default} {
    if { [info exists ::env($name)] && $::env($name) ne "" } { return $::env($name) }
    return $default
}

set in_odb    $::env(ECO_IN_ODB)
set targets   $::env(ECO_TARGETS)
set out_dir   $::env(ECO_OUT_DIR)
source [file join [file dirname [info script]] eco_common.tcl]
set max_um    [env_or ECO_MAX_DIST_UM 25]
set keepout   [env_or ECO_KEEPOUT_X_UM ""]
set drt_iters [env_or ECO_DRT_ITERS 32]
set dry_run   [env_or ECO_DRY_RUN 0]
set diode_name [env_or ECO_DIODE_CELL gf180mcu_fd_sc_mcu7t5v0__antenna]
set diode_pin  [env_or ECO_DIODE_PIN I]
set fill_pats  [env_or ECO_FILL_CELLS "gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*"]

file mkdir $out_dir
read_db $in_odb

set db    [ord::get_db]
set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]
set top   [$block getName]

# Incremental global routing brackets the edits, so the nets that gain a
# diode get guides that reach it; without this detailed_route leaves the new
# pins unconnected (job 10250). Same layer settings as the flow (RT_*_LAYER,
# GRT_ADJUSTMENT).
set rt_min [env_or ECO_RT_MIN Metal2]
set rt_max [env_or ECO_RT_MAX Metal5]
set_routing_layers -signal $rt_min-$rt_max -clock $rt_min-$rt_max
set_global_routing_layer_adjustment $rt_min-$rt_max [env_or ECO_GRT_ADJUSTMENT 0.3]
if { !$dry_run } { global_route -start_incremental -allow_congestion }

set diode_master [$db findMaster $diode_name]
if { $diode_master eq "NULL" || $diode_master eq "" } {
    puts stderr "\[ECO\] diode master $diode_name not found"; exit 1
}
set diode_w [$diode_master getWidth]
puts "\[ECO\] $top: diode $diode_name width [expr {$diode_w / double($dbu)}] um, dbu $dbu"

# Keepout columns in DBU.
set ko [list]
foreach {a b} $keepout { lappend ko [list [expr {round($a * $dbu)}] [expr {round($b * $dbu)}]] }
proc in_keepout {x0 x1} {
    foreach k $::ko {
        lassign $k a b
        if { $x1 > $a && $x0 < $b } { return 1 }
    }
    return 0
}

# Metal2 power shapes (PDN stripes and the Via1/Via2 stacks under them). A
# diode whose pin sits under one gets its Metal2 access shorted to the rail:
# job 10252 put ANTENNA_ECO_2/_16 there and drew 3 Metal2 shorts to VDD/VSS.
# Binned by y so the slot filter stays fast.
set pwr_margin [expr {round([env_or ECO_PWR_MARGIN_UM 0.6] * $dbu)}]
set bin [expr {10 * $dbu}]
set pwr [dict create]
set npwr 0
foreach n [$block getNets] {
    if { ![$n isSpecial] } { continue }
    set st [$n getSigType]
    if { $st ne "POWER" && $st ne "GROUND" } { continue }
    foreach sw [$n getSWires] {
        foreach sb [$sw getWires] {
            if { [$sb isVia] } {
                set v [$sb getTechVia]
                if { $v eq "NULL" } { set v [$sb getBlockVia] }
                if { $v eq "NULL" } { continue }
                set lays [list [[$v getBottomLayer] getName] [[$v getTopLayer] getName]]
                if { [lsearch $lays Metal2] < 0 } { continue }
            } elseif { [[$sb getTechLayer] getName] ne "Metal2" } { continue }
            set b [list [expr {[$sb xMin] - $pwr_margin}] [expr {[$sb yMin] - $pwr_margin}] \
                        [expr {[$sb xMax] + $pwr_margin}] [expr {[$sb yMax] + $pwr_margin}]]
            for { set k [expr {[lindex $b 1] / $bin}] } { $k <= [lindex $b 3] / $bin } { incr k } {
                dict lappend pwr $k $b
            }
            incr npwr
        }
    }
}
puts "\[ECO\] $npwr Metal2 power shapes to keep diodes clear of"
proc near_power {x0 y0 x1 y1} {
    for { set k [expr {$y0 / $::bin}] } { $k <= $y1 / $::bin } { incr k } {
        if { ![dict exists $::pwr $k] } { continue }
        foreach b [dict get $::pwr $k] {
            lassign $b a0 b0 a1 b1
            if { $x1 > $a0 && $x0 < $a1 && $y1 > $b0 && $y0 < $b1 } { return 1 }
        }
    }
    return 0
}

# Filler slots wide enough for the diode, outside the keepouts and clear of
# Metal2 power. Only the part of the slot the diode will occupy is checked.
set slots [list]
set n_pwr_reject 0
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    set mn [$m getName]
    set is_fill 0
    foreach p $fill_pats { if { [string match $p $mn] } { set is_fill 1; break } }
    if { !$is_fill || [$m getWidth] < $diode_w } { continue }
    set bb [$inst getBBox]
    if { [in_keepout [$bb xMin] [$bb xMax]] } { continue }
    if { [near_power [$bb xMin] [$bb yMin] [expr {[$bb xMin] + $diode_w}] [$bb yMax]] } {
        incr n_pwr_reject; continue
    }
    lappend slots $inst
}
puts "\[ECO\] [llength $slots] filler slots can take a diode ($n_pwr_reject rejected near Metal2 power)"

# Read targets.
set fh [open $targets r]
set todo [list]
while { [gets $fh line] >= 0 } {
    if { [string trim $line] eq "" } { continue }
    lassign [split $line "\t"] net_name pin_path
    lappend todo [list $net_name $pin_path]
}
close $fh
puts "\[ECO\] [llength $todo] target pins"

set used [dict create]
set placed 0
set skipped [list]
set n 0
foreach t $todo {
    lassign $t net_name pin_path
    set slash [string last "/" $pin_path]
    set inst_name [string range $pin_path 0 [expr {$slash - 1}]]
    set mterm     [string range $pin_path [expr {$slash + 1}] end]

    set net  [$block findNet $net_name]
    set inst [$block findInst $inst_name]
    if { $net eq "NULL" || $inst eq "NULL" } {
        puts "\[ECO\] SKIP $pin_path: net or instance not found"
        lappend skipped $pin_path; continue
    }
    if { [$inst findITerm $mterm] eq "NULL" } {
        puts "\[ECO\] SKIP $pin_path: no pin $mterm"
        lappend skipped $pin_path; continue
    }
    # Cell centre stands in for the pin: std cells are a few um wide.
    set ib [$inst getBBox]
    set px [expr {([$ib xMin] + [$ib xMax]) / 2}]
    set py [expr {([$ib yMin] + [$ib yMax]) / 2}]

    # Nearest unused slot (Manhattan, slot centre to pin).
    set best ""; set best_d 1e30
    foreach s $slots {
        if { [dict exists $used [$s getName]] } { continue }
        set sb [$s getBBox]
        set d [expr {abs(([$sb xMin] + [$sb xMax]) / 2 - $px) + abs(([$sb yMin] + [$sb yMax]) / 2 - $py)}]
        if { $d < $best_d } { set best $s; set best_d $d }
    }
    set best_um [expr {$best_d / double($dbu)}]
    if { $best eq "" || $best_um > $max_um } {
        puts [format "\[ECO\] SKIP %s: nearest slot %.1f um away" $pin_path $best_um]
        lappend skipped $pin_path; continue
    }

    set sb [$best getBBox]
    set loc_x [$sb xMin]; set loc_y [$sb yMin]
    set orient [$best getOrient]
    set slot_name [$best getName]
    dict set used $slot_name 1

    incr n
    set dname "[env_or ECO_NAME_PREFIX ANTENNA_ECO]_$n"
    if { !$dry_run } {
        odb::dbInst_destroy $best
        set d [odb::dbInst_create $block $diode_master $dname]
        if { $d eq "NULL" } { error "diode instance $dname could not be created (name already in use? set ECO_NAME_PREFIX uniquely)" }
        $d setOrient $orient
        $d setLocation $loc_x $loc_y
        $d setPlacementStatus FIRM
        set dit [$d findITerm $diode_pin]
        if { [catch { $dit connect $net }] } { odb::dbITerm_connect $dit $net }
    }
    incr placed
    puts [format "\[ECO\] %s on %s at (%.2f, %.2f) %s, %.1f um from %s (was %s)" \
        $dname $net_name [expr {$loc_x / double($dbu)}] [expr {$loc_y / double($dbu)}] \
        $orient $best_um $pin_path $slot_name]
}
puts "\[ECO\] placed $placed diode(s), skipped [llength $skipped]"

if { $dry_run } { puts "\[ECO\] dry run: stopping before reroute"; exit 0 }
if { $placed == 0 } { puts "\[ECO\] nothing placed"; exit 2 }

global_route -end_incremental -allow_congestion
foreach t $todo {
    set nn [$block findNet [lindex $t 0]]
    if { $nn ne "NULL" } { puts "\[ECO\] guides [llength [$nn getGuides]] on [lindex $t 0]" }
}

# Power pins of the new cells, then refill what the diodes left of each slot.
# Fillers first, then global_connect, so the new fillers get VDD/VSS too
# (job 10269: two unconnected fillcaps failed LVS).
filler_placement $fill_pats
global_connect

# Temporary Metal2 blockages over the keepout columns while rerouting.
set obs [eco_m2_reroute_obstructions $block $keepout]

detailed_route -droute_end_iter $drt_iters -or_seed 42 -verbose 1 \
    -output_drc $out_dir/$top.drc

foreach o $obs { odb::dbObstruction_destroy $o }

puts "\[ECO\] post-ECO antenna check:"
check_antennas -verbose

write_db      $out_dir/$top.odb
write_def     $out_dir/$top.def
write_verilog $out_dir/$top.nl.v
puts "\[ECO\] wrote $out_dir/$top.{odb,def,nl.v,drc}"
