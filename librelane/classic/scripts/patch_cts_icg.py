#!/usr/bin/env python3
"""Patch LibreLane's cts.tcl so TritonCTS also builds a tree on each ICG's Q net.

usage: patch_cts_icg.py path/to/scripts/openroad/cts.tcl   (idempotent)
"""
import sys
p = sys.argv[1]
s = open(p).read()
if "icg_clk_nets" in s:
    print("patch_cts_icg: already patched"); sys.exit(0)
anchor = "log_cmd clock_tree_synthesis {*}$arg_list"
assert s.count(anchor) == 1, "anchor not found in cts.tcl"
inject = '''# --- patch_cts_icg.py: give every ICG output net its own clock tree
set icg_clk_nets [list]
foreach inst [[ord::get_db_block] getInsts] {
    if { [string match "*__icgtp_*" [[$inst getMaster] getName]] } {
        lappend icg_clk_nets [[[$inst findITerm Q] getNet] getName]
    }
}
# -clk_nets replaces CTS's own net discovery, so also keep every net STA already
# calls a clock net (the reset controller's clk_gate output, ~1650 sinks, etc.).
foreach clk [all_clocks] {
    foreach n [sta::find_clk_nets $clk] {
        set nm [$n getName]
        if { [lsearch -exact $icg_clk_nets $nm] < 0 && $nm ne $::env(CLOCK_NET) } {
            lappend icg_clk_nets $nm
        }
    }
}
if { [llength $icg_clk_nets] > 0 } {
    puts "\\[INFO\\] CTS: adding [llength $icg_clk_nets] extra clock nets to -clk_nets"
    lappend arg_list -clk_nets [concat [list $::env(CLOCK_NET)] $icg_clk_nets]
}
'''
open(p, "w").write(s.replace(anchor, inject + anchor))
print("patch_cts_icg: patched", p)
