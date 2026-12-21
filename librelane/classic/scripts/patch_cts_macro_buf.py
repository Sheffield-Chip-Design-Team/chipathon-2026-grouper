#!/usr/bin/env python3
"""Patch LibreLane's cts.tcl so the clock buffer that drives a macro's clock pin is a named master.

With small CTS buffers (rh2: clkbuf_2/4/8, which saves 43,000 um^2 of clock tree) the leaf that
drives two or three SRAM CLK pins is a clkbuf_8, and the SRAM clock slew at max_ss reaches 5.8 ns
against the 3 ns limit. After detailed routing the row has no room to upsize it; straight after
CTS, before legalisation, it has.

usage: patch_cts_macro_buf.py path/to/scripts/openroad/cts.tcl <master>   (idempotent)
"""
import sys
p, master = sys.argv[1], sys.argv[2]
s = open(p).read()
if "patch_cts_macro_buf" in s:
    print("patch_cts_macro_buf: already patched"); sys.exit(0)
anchor = "set_propagated_clock [all_clocks]"
assert s.count(anchor) == 1, "anchor not found in cts.tcl"
inject = '''# --- patch_cts_macro_buf.py: strong driver for every macro clock pin
set macro_buf [[ord::get_db] findMaster %s]
if { $macro_buf eq "NULL" } { error "patch_cts_macro_buf: no master %s" }
set macro_drv [dict create]; set macro_pins 0
foreach inst [[ord::get_db_block] getInsts] {
    if { ![[$inst getMaster] isBlock] } { continue }
    foreach it [$inst getITerms] {
        if { ![$it isInputSignal] || [$it getNet] eq "NULL" } { continue }
        if { [[$it getNet] getSigType] ne "CLOCK" && [[$it getMTerm] getName] ne "CLK" } { continue }
        incr macro_pins
        set d [[$it getNet] getFirstOutput]
        if { $d eq "NULL" || ![string match "*clkbuf*" [[[$d getInst] getMaster] getName]] } {
            error "patch_cts_macro_buf: macro clock pin [$inst getName]/[[$it getMTerm] getName] is not driven by a clock buffer"
        }
        dict set macro_drv [[$d getInst] getName] [$d getInst]
    }
}
if { $macro_pins == 0 } { error "patch_cts_macro_buf: no macro clock pin found" }
dict for {n i} $macro_drv {
    puts "\\[INFO\\] CTS: macro clock driver $n [[$i getMaster] getName] -> [$macro_buf getName]"
    $i swapMaster $macro_buf
    if { [[$i getMaster] getName] ne [$macro_buf getName] } { error "patch_cts_macro_buf: $n is still [[$i getMaster] getName]" }
}
# Heavily loaded clock buffers: the tree is built from clkbuf_8, and a mid-tree buffer that fans
# out to a dozen leaves carries 0.5-0.85 pF (rh3: 4.58 ns slew at the leaf inputs at max_ss).
# Repeater spacing and CTS's own cap target do not change that net, so size the driver to its load:
# over 0.40 pF the macro master, over 0.25 pF a clkbuf_16. Loads are read from the timer in farads.
estimate_parasitics -placement
proc ::patch_cts_scene {} {
    foreach c {sta::cmd_scene sta::cmd_corner} { if { [llength [info commands ::$c]] } { return [$c] } }
    error "patch_cts_macro_buf: this OpenROAD has neither sta::cmd_scene nor sta::cmd_corner"
}
proc ::patch_cts_load_pf { inst } {
    # load on the instance's output net in pF; errors if it cannot be read
    set out ""
    foreach it [$inst getITerms] { if { [$it isOutputSignal] } { set out $it } }
    if { $out eq "" || [$out getNet] eq "NULL" } { error "patch_cts_macro_buf: [$inst getName] has no driven net" }
    set net [get_nets [[$out getNet] getName]]
    if { [llength $net] != 1 } { error "patch_cts_macro_buf: net of [$inst getName] not found in the timer" }
    set f [[lindex $net 0] capacitance [::patch_cts_scene] max]
    if { ![string is double -strict $f] || $f <= 0 || $f > 1e-9 } { error "patch_cts_macro_buf: load of [$inst getName] reads $f F" }
    return [expr {$f * 1e12}]
}
set n16 [[ord::get_db] findMaster gf180mcu_fd_sc_mcu7t5v0__clkbuf_16]
if { $n16 eq "NULL" } { error "patch_cts_macro_buf: no master clkbuf_16" }
set clk_bufs {}
foreach inst [[ord::get_db_block] getInsts] {
    if { ![string match "*__clkbuf_*" [[$inst getMaster] getName]] } { continue }
    set on_clock 0
    foreach it [$inst getITerms] {
        if { [$it isOutputSignal] && [$it getNet] ne "NULL" && [[$it getNet] getSigType] eq "CLOCK" } { set on_clock 1 }
    }
    if { $on_clock } { lappend clk_bufs $inst }
}
if { [llength $clk_bufs] < [dict size $macro_drv] } { error "patch_cts_macro_buf: only [llength $clk_bufs] clock buffers found" }
# Resizing a buffer raises the load on the buffer above it, so repeat until a pass changes nothing.
set resized 0
for { set pass 1 } { $pass <= 5 } { incr pass } {
    if { $pass > 1 } { estimate_parasitics -placement }
    set todo {}
    foreach i $clk_bufs {
        set cap [::patch_cts_load_pf $i]
        set want [expr {$cap > 0.40 ? $macro_buf : ($cap > 0.25 ? $n16 : "")}]
        if { $want eq "" || [[$i getMaster] getWidth] >= [$want getWidth] } { continue }
        lappend todo [list $i $cap $want]
    }
    if { ![llength $todo] } { break }
    foreach t $todo {
        lassign $t i cap want
        puts "\\[INFO\\] CTS: loaded clock buffer [$i getName] [format %%.3f $cap] pF [[$i getMaster] getName] -> [$want getName]"
        $i swapMaster $want
        if { [[$i getMaster] getName] ne [$want getName] } { error "patch_cts_macro_buf: [$i getName] is still [[$i getMaster] getName]" }
        incr resized
    }
}
# Postconditions, on loads re-read after the swaps (a bigger buffer changes its own driver's load).
estimate_parasitics -placement
set bad 0
dict for {n i} $macro_drv {
    if { [[$i getMaster] getName] ne [$macro_buf getName] } { puts "\\[ERROR\\] CTS: macro clock driver $n is [[$i getMaster] getName]"; incr bad }
}
foreach i $clk_bufs {
    set cap [::patch_cts_load_pf $i]; set w [[$i getMaster] getWidth]
    if { ($cap > 0.40 && $w < [$macro_buf getWidth]) || ($cap > 0.25 && $w < [$n16 getWidth]) } {
        puts "\\[ERROR\\] CTS: clock buffer [$i getName] [[$i getMaster] getName] drives [format %%.3f $cap] pF"; incr bad
    }
}
if { $bad } { error "patch_cts_macro_buf: $bad clock buffers undersized after the resize" }
puts "\\[INFO\\] CTS: macro_buf check passed: $macro_pins macro clock pins on [dict size $macro_drv] drivers, all [$macro_buf getName]; [llength $clk_bufs] clock buffers read, $resized resized for load, 0 undersized"
''' % (master, master)
open(p, "w").write(s.replace(anchor, inject + anchor))
print("patch_cts_macro_buf: patched", p)
