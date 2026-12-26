# EM of the supply entry and the grid behind it: PDNSim on VDD and VSS with the
# sources only at the template's west supply fingers. Driven by em_psm_run.sh;
# check the output with em_psm_check.py.
#
# Env:
#   REPO PDK_ROOT CORNER RC V OUT ODB SDCF [SPEF]
#   REBUILD=1    rebuild the PDN from PDN_CFG_PROTO first (placed, unrouted odb
#                only: routed signal wires short the new grid). Routing
#                obstructions are removed first, as the flow's GeneratePDN step
#                runs before AddRoutingObstructions.
#   PDNENV SCRIPTS_DIR   LibreLane's _env.tcl and scripts, for the rebuild
#   WEST=1       add the west bridges and under-ring stack (ace_pdn_west.tcl)
#                if the odb does not have them yet; sources are then Metal2 pins
#                over the fingers at x 0..1, as in silicon. WEST=0: sources are
#                Metal4 pins over each finger's landing on its ring.
#   PRUNE=1      keep one Via3 per SRAM macro and net. PDNSim joins a macro's
#                pin shapes into one node, so grid current otherwise bypasses
#                through the macro at zero resistance (EM review, 18 Dec 2026).
#   CASE         ram (default): clock gate on, SRAM bank 0 enabled every cycle,
#                bank 1 idle, writes 10% of accesses; stress: ram plus every
#                register and input toggling at 0.5; running: clock gate on
#   CORNER       liberty corner; em_psm_run.sh uses ff_125C_3v60, the highest
#                load at the temperature the EM limits are for
#   SRAM_ONE_EDGE=1 (default) charge SRAM CLK energy once per cycle
#   TEMPLATE_DEF, RING (for WEST; defaults from em_psm_run.sh)
set R $::env(REPO); set c $::env(CORNER); set rc $::env(RC); set OUT $::env(OUT)
set P $::env(PDK_ROOT)/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
proc env_or {k d} { expr {[info exists ::env($k)] && $::env($k) ne "" ? $::env($k) : $d} }

read_db $::env(ODB)
set block [ord::get_db_block]; set tech [ord::get_db_tech]
if {[env_or REBUILD 0]} {
    source $::env(PDNENV)
    set ::env(_TCL_ENV_IN) $::env(PDNENV)
    set ::env(PDN_CFG) $::env(PDN_CFG_PROTO)
    set n 0
    foreach o [$block getObstructions] { odb::dbObstruction_destroy $o; incr n }
    foreach net {VDD VSS} {
        set nt [$block findNet $net]
        foreach sw [$nt getSWires] { odb::dbSWire_destroy $sw }
        foreach bt [$nt getBTerms] { foreach bp [$bt getBPins] { odb::dbBPin_destroy $bp } }
    }
    puts "REBUILD: $n routing obstructions removed"
    source $::env(SCRIPTS_DIR)/openroad/common/set_power_nets.tcl
    source $::env(PDN_CFG)
    pdngen
}

proc has_west_bridges {} {
    # A Metal2 VDD special wire starting at x 0 is a bridge.
    foreach sw [[[ord::get_db_block] findNet VDD] getSWires] {
        foreach sb [$sw getWires] {
            if {![$sb isVia] && [[$sb getTechLayer] getName] eq "Metal2" && [$sb xMin] == 0} { return 1 }
        }
    }
    return 0
}
set west [env_or WEST 0]
if {$west && ![has_west_bridges]} {
    source $R/librelane/classic/eco/ace_pdn_west.tcl
    ace_pdn_west $::env(TEMPLATE_DEF) $::env(RING)
}
foreach net {VDD VSS} { catch {check_power_grid -net $net -error_file $OUT/$net-grid.rpt} e; puts "check_power_grid $net: $e" }

if {[env_or PRUNE 0]} {
    set kept 0; set gone 0
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getName] ne "gf180mcu_ocd_ip_sram__sram1024x8m8wm1"} continue
        set ib [$inst getBBox]
        foreach net {VDD VSS} {
            set best ""; set bestc -1; set lst {}
            foreach sw [[$block findNet $net] getSWires] { foreach sb [$sw getWires] {
                if {![$sb isVia]} continue
                set v [$sb getBlockVia]; if {$v == "NULL"} { set v [$sb getTechVia] }
                set cuts 0; set cl ""
                foreach vb [$v getBoxes] { set l [$vb getTechLayer]; if {[$l getType] == "CUT"} { incr cuts; set cl [$l getName] } }
                if {$cl ne "Via3"} continue
                if {[$sb xMin] < [$ib xMin] - 2000 || [$sb xMax] > [$ib xMax] + 2000 || [$sb yMin] < [$ib yMin] - 2000 || [$sb yMax] > [$ib yMax] + 2000} continue
                lappend lst $sb
                if {$cuts > $bestc} { set bestc $cuts; set best $sb }
            } }
            foreach sb $lst { if {$sb ne $best} { odb::dbSBox_destroy $sb; incr gone } else { incr kept } }
        }
    }
    puts "PRUNE: kept $kept SRAM Via3, removed $gone"
}

# Power with the clk_soc gate on (see power.tcl) and the chosen workload.
set slib $R/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__$c.lib
if {[env_or SRAM_ONE_EDGE 1]} {
    exec python3 $R/hw/pd/checks/sram_lib_one_edge.py $slib $OUT/sram_one_edge.lib
    set slib $OUT/sram_one_edge.lib
}
read_liberty $P/gf180mcu_fd_sc_mcu7t5v0__$c.lib
read_liberty $slib
read_sdc $::env(SDCF)
set_propagated_clock [all_clocks]
if {[info exists ::env(SPEF)] && $::env(SPEF) ne ""} {
    read_spef $::env(SPEF)
} else {
    set_wire_rc -signal -layer Metal2; set_wire_rc -clock -layer Metal3; estimate_parasitics -placement
}
report_power > /dev/null
set case [env_or CASE ram]
# stress: every register output and input toggles at 0.5 per cycle. Not
# -global, which also overrides the clock nets' activity and so cuts clock
# power (13.4 -> 5.6 mW; EM review, 18 Dec 2026).
if {$case eq "stress"} {
    set_power_activity -input -activity 0.5
    set_power_activity -pins [get_pins -of_objects [all_registers -cells] -filter "direction==output"] -activity 0.5
}
set_power_activity -pins [get_pins u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E] -activity 0 -duty 1
# SRAM activity. ram_ss enables one bank per access (ram_addr[10]), so:
#   SRAM_BANK=0    bank 0 (gen_sram[0..3]) enabled every cycle, bank 1 idle (default)
#   SRAM_BANK=1    bank 1 (gen_sram[4..7]) every cycle, bank 0 idle
#   SRAM_BANK=alt  the banks alternate every cycle (each enabled half the time)
# SRAM_WRITE is the fraction of cycles that write (GWEN low), 0 to 1; unset,
# GWEN gets the signed-off activity 0.2, duty 0.9.
if {$case eq "ram" || $case eq "stress"} {
    set bank [env_or SRAM_BANK 0]; set wr [env_or SRAM_WRITE 0.1]
    foreach m [get_cells -hier -filter "ref_name==gf180mcu_ocd_ip_sram__sram1024x8m8wm1"] {
        set cen [get_pins -of_objects $m -filter "name==CEN"]; set gw [get_pins -of_objects $m -filter "name==GWEN"]
        if {![regexp {gen_sram\\?\[([0-7])\\?\]} [get_full_name $m] -> k]} { error "SRAM [get_full_name $m]: no bank index" }
        set mine [expr {$k >= 4}]
        if {$bank eq "alt"} {
            set_power_activity -pins $cen -activity 1 -duty 0.5
        } elseif {$bank == $mine} {
            set_power_activity -pins $cen -activity 0 -duty 0
        } else {
            set_power_activity -pins $cen -activity 0 -duty 1
        }
        if {[env_or SRAM_WRITE ""] eq ""} {
            set_power_activity -pins $gw -activity 0.2 -duty 0.9   ;# as signed off
        } else {
            # a write fraction w toggles GWEN at most 2 w (1 - w) per cycle
            set_power_activity -pins $gw -activity [expr {2.0 * $wr * (1.0 - $wr)}] -duty [expr {1.0 - $wr}]
        }
    }
    puts "SRAM activity: bank $bank, write fraction $wr"
}
report_power
set tot [lindex [sta::design_power [sta::cmd_scene]] 3]
puts [format "POWER %s %.2f mW %.2f mA" $case [expr {$tot * 1e3}] [expr {$tot / $::env(V) * 1e3}]]

# Sources.
set m2 [$tech findLayer Metal2]; set m4 [$tech findLayer Metal4]
set f [open $OUT/shapes.csv w]
foreach net {VDD VSS} {
    set nt [$block findNet $net]
    foreach bt [$nt getBTerms] { foreach bp [$bt getBPins] { odb::dbBPin_destroy $bp } }
    set bt [lindex [$nt getBTerms] 0]
    foreach {a b} $::env(FINGERS_$net) {
        set bp [odb::dbBPin_create $bt]
        if {$west} {
            odb::dbBox_create $bp $m2 0 [expr {int($a*2000)}] 2000 [expr {int($b*2000)}]
        } else {
            set x1 [expr {int($::env(RING_$net\_X1)*2000)}]; set x2 [expr {int($::env(RING_$net\_X2)*2000)}]
            odb::dbBox_create $bp $m4 $x1 [expr {int($a*2000)}] $x2 [expr {int($b*2000)}]
        }
        $bp setPlacementStatus FIRM
    }
    foreach sw [$nt getSWires] { foreach sb [$sw getWires] {
        if {[$sb isVia]} {
            set v [$sb getBlockVia]; if {$v == "NULL"} { set v [$sb getTechVia] }
            set cuts 0; set cl ""
            foreach vb [$v getBoxes] { set l [$vb getTechLayer]; if {[$l getType] == "CUT"} { incr cuts; set cl [$l getName] } }
            puts $f "$net,via,$cl,[$sb xMin],[$sb yMin],[$sb xMax],[$sb yMax],$cuts"
        } else {
            puts $f "$net,wire,[[$sb getTechLayer] getName],[$sb xMin],[$sb yMin],[$sb xMax],[$sb yMax],0"
        }
    } }
    foreach {a b} $::env(FINGERS_$net) {
        puts $f "$net,finger,Metal2,0,[expr {int($a*2000)}],2000,[expr {int($b*2000)}],0"
    }
}
close $f
# Instance boxes: a branch the grid shapes do not hold must lie inside a cell
# or macro (its own supply pins), or the check fails.
set f [open $OUT/insts.csv w]
foreach inst [$block getInsts] {
    set ib [$inst getBBox]
    puts $f "[[$inst getMaster] getName],[$ib xMin],[$ib yMin],[$ib xMax],[$ib yMax]"
}
close $f
set_pdnsim_net_voltage -net VDD -voltage $::env(V)
set_pdnsim_net_voltage -net VSS -voltage 0
foreach net {VDD VSS} {
    analyze_power_grid -net $net -source_type FULL -enable_em -em_outfile $OUT/em_$net.rpt -voltage_file $OUT/v_$net.rpt
    write_pg_spice -net $net -source_type FULL $OUT/$net.sp
}
