#!/usr/bin/env python3
"""Patch a private LibreLane CTS script for gated clocks and optional no-dummy trials."""
import argparse
from pathlib import Path

ICG_INJECTION = r'''# --- patch_cts_icg.py: give every ICG output net its own clock tree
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
    puts "\[INFO\] CTS: adding [llength $icg_clk_nets] extra clock nets to -clk_nets"
    lappend arg_list -clk_nets [concat [list $::env(CLOCK_NET)] $icg_clk_nets]
}
'''
ANCHOR = 'log_cmd clock_tree_synthesis {*}$arg_list'


def patch(path: Path, no_dummy_loads: bool = False) -> None:
    text = path.read_text()
    if text.count(ANCHOR) != 1:
        raise RuntimeError(f'{path}: expected one CTS invocation')
    if 'icg_clk_nets' not in text:
        text = text.replace(ANCHOR, ICG_INJECTION + ANCHOR)
    if no_dummy_loads and 'lappend arg_list -dont_use_dummy_load' not in text:
        text = text.replace(ANCHOR,
            '# grouper: no dummy loads for an explicit CTS trial\n'
            'puts "\\[INFO\\] CTS: dummy clock loads disabled"\n'
            'lappend arg_list -dont_use_dummy_load\n' + ANCHOR)
    path.write_text(text)
    print(f'patch_cts_icg: gated clock trees enabled; no_dummy_loads={no_dummy_loads}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('path', type=Path)
    parser.add_argument('--no-dummy-loads', action='store_true')
    args = parser.parse_args()
    patch(args.path, args.no_dummy_loads)
