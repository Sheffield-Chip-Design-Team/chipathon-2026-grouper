"""Add -use_diamond_legalizer to LibreLane's dpl.tcl for the Odb.DiodesOnPorts step only.

dpl.tcl serves every detailed_placement in the flow. The flag is added through a Tcl
expression on SAVE_ODB, which lies under the step directory (NN-odb-diodesonports/...),
so the other legalisations keep the default negotiation legaliser. Idempotent.
"""
import sys

p = sys.argv[1]
s = open(p).read()
ANCHOR = "-max_displacement [subst { $::env(PL_MAX_DISPLACEMENT_X) $::env(PL_MAX_DISPLACEMENT_Y) }]"
FLAG = (' {*}[expr {[info exists ::env(SAVE_ODB)] && [string match "*-odb-diodesonports/*"'
        ' $::env(SAVE_ODB)] ? "-use_diamond_legalizer" : ""}]')
if FLAG in s:
    sys.exit(0)
if "-use_diamond_legalizer" in s:
    sys.exit(f"{p}: already has an unconditional -use_diamond_legalizer")
if s.count(ANCHOR) != 1:
    sys.exit(f"{p}: detailed_placement anchor not found exactly once")
open(p, "w").write(s.replace(ANCHOR, ANCHOR + FLAG))
print(f"patched {p}: diamond legaliser in Odb.DiodesOnPorts only")
