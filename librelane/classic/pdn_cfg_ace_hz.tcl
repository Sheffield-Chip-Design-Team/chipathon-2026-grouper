# PDN for the ACE slot (config_ace_hz.yaml): pdn_cfg.tcl plus the supply-entry
# fix for issue #57, sized against the 125 C EM limits (see
# hw/pd/checks/em_psm_run.sh and reports/ for the check).
#
#  * PDN_ENTRY_STRAPS: a Metal5 strap over each west supply finger, plus one
#    more per net, so each finger feeds the core grid directly.
#  * PDN_EXTRA_VSTRAPS: Metal4 straps that carry the entry current north.
#  * ace_pdn_west (eco/ace_pdn_west.tcl), run straight after pdngen: Metal2
#    bridges from the template's fingers, each into the ring through its own
#    48-cut Via2 array (ballast, so the six fingers share the load), a
#    Metal2/Metal3 stack under the west ring sides, Metal5 columns over both
#    west ring sides for the full height, and Metal2 pins over the fingers.
#    In the odb, so routing, DRC and LVS see them (they replace the GDS-only
#    scripts/build_ace_pdn_bridges.py). The Metal5 straps and ring sides of
#    each net are cut back where they would cross the other net's column; the
#    supply pins are then clipped to the grid as it stands, which drops the
#    west slot-edge stubs of those straps (the template has no pins there)
#    and the pins pdngen puts on the entry and extra straps (they end at the
#    core ring, not the slot edge). The ring and strap pins on the other
#    three edges are kept.
#
# The lists live here, not in the YAML: LibreLane rejects unknown config keys.
# An environment value overrides them (em_psm_run.sh uses that to try others).
set _ace_dir [file dirname [file normalize [info script]]]
if { ![info exists ::env(PDN_ENTRY_STRAPS)] } {
    set ::env(PDN_ENTRY_STRAPS) {
        VSS 21.11 9.9  VSS 45.735 9.9  VSS 59.265 9.9  VSS 71.115 9.9  VSS 83.89 9.9  VSS 101.48 9.9
        VDD 133.885 9.9  VDD 145.735 9.9  VDD 159.265 9.9  VDD 171.115 9.9  VDD 183.89 9.9  VDD 197.18 9.9
    }
}
if { ![info exists ::env(PDN_EXTRA_VSTRAPS)] } {
    set ::env(PDN_EXTRA_VSTRAPS) {VDD 67.76 5.04  VSS 157.92 5.04  VSS 40.6 9.52  VSS 85.4 9.52}
}
source $_ace_dir/pdn_cfg.tcl

if { ![info exists ::env(ACE_PDN_WEST)] || $::env(ACE_PDN_WEST) } {
    source $_ace_dir/eco/ace_pdn_west.tcl
    set ::ace_pdn_west_template [expr {[info exists ::env(ACE_TEMPLATE_DEF)] ? $::env(ACE_TEMPLATE_DEF) \
        : [file normalize $_ace_dir/../../hw/pd/integration/A12/project_defs/ACE/A12_ACE.def]}]
    if { [llength [info commands ::pdngen_before_ace]] == 0 } {
        rename ::pdngen ::pdngen_before_ace
        proc ::pdngen {args} {
            uplevel 1 [list ::pdngen_before_ace {*}$args]
            # only after a real grid build (not pdngen -ripup / -report_only)
            if { [lsearch -regexp $args {^-(ripup|report_only)$}] < 0 } {
                ace_pdn_west $::ace_pdn_west_template
            }
        }
    }
}
