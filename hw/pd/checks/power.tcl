# report_power on a layout (final/ unless ODB/SPEF are set). Env: REPO PDK_ROOT CORNER RC [ODB SPEF SDC]
#
# The reset controller's clock gate (u_icg) sits at the root of clk_soc. Left at
# default activity, OpenSTA gives its enable a duty of about 0.22, so every flop
# and SRAM clock is charged at 0.39x its real rate (EM review, 18 Dec 2026). The
# enable is 1 whenever the chip runs, so every case below holds it at 1.
#   running   default activity, clock gate on
#   ram       running + firmware executing from RAM: bank 0 (gen_sram[0..3]) enabled
#             every cycle, writes 10% of accesses; bank 1 idle. The EM design
#             case (em_psm_entry.tcl uses the same).
#   stress    ram + every register output and input toggling at 0.5 per cycle
#             (not -global, which would also lower the clock nets' activity)
set R $::env(REPO); set c $::env(CORNER); set rc $::env(RC)
set P $::env(PDK_ROOT)/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
set odb  [expr {[info exists ::env(ODB)]  ? $::env(ODB)  : "$R/final/odb/grouper_soc_chip_core.odb"}]
set sdc  [expr {[info exists ::env(SDC)]  ? $::env(SDC)  : "$R/final/sdc/grouper_soc_chip_core.sdc"}]
set spef [expr {[info exists ::env(SPEF)] ? $::env(SPEF) : "$R/final/spef/$rc/grouper_soc_chip_core.$rc.spef"}]
read_db $odb
read_liberty $P/gf180mcu_fd_sc_mcu7t5v0__$c.lib
# The SRAM liberty puts the per-access CLK energy on both rise_power and
# fall_power, so each access is charged twice; sram_lib_one_edge.py zeroes the
# fall tables (EM review, 18 Dec 2026).
set slib $R/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__$c.lib
set tmp [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] sram_one_edge_[pid].lib]
exec python3 $R/hw/pd/checks/sram_lib_one_edge.py $slib $tmp
read_liberty $tmp
file delete $tmp
read_sdc $sdc
set_propagated_clock [all_clocks]
read_spef $spef
# Power must be initialised before any activity override, or OpenROAD 26Q3/26Q4
# leaves sequential power NaN.
report_power > /dev/null

proc clock_gate_on {} {
    set_power_activity -pins [get_pins u_grouper_soc_top.u_reset_controller.u_clk_gate.u_icg/E] -activity 0 -duty 1
}
proc ram_from_bank0 {} {
    foreach m [get_cells -hier -filter "ref_name==gf180mcu_ocd_ip_sram__sram1024x8m8wm1"] {
        set name [get_full_name $m]
        set cen [get_pins -of_objects $m -filter "name==CEN"]
        set gw  [get_pins -of_objects $m -filter "name==GWEN"]
        if {[regexp {gen_sram\\?\[([0-7])\\?\]} $name -> k] && $k < 4} {
            set_power_activity -pins $cen -activity 0 -duty 0
        } else {
            set_power_activity -pins $cen -activity 0 -duty 1
        }
        set_power_activity -pins $gw -activity 0.2 -duty 0.9
    }
}
proc report_case {label} {
    puts "== $label"; report_power
    set p [sta::design_power [sta::cmd_scene]]
    set tot [lindex $p 3]
    set v [expr {[info exists ::env(V)] ? $::env(V) : 3.3}]
    puts [format "CASE %-8s %.2f mW  %.2f mA at %.2f V" [lindex $label 0] [expr {$tot*1e3}] [expr {$tot/$v*1e3}] $v]
}

clock_gate_on
report_case "running (default activity, clock gate on)"
ram_from_bank0
report_case "ram (running + RAM bank 0 enabled every cycle)"
set_power_activity -input -activity 0.5
set_power_activity -pins [get_pins -of_objects [all_registers -cells] -filter "direction==output"] -activity 0.5
report_case "stress (ram + registers and inputs 0.5/cycle)"
