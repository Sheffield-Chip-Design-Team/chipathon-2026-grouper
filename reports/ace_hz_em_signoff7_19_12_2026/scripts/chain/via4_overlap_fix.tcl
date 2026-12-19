# Routed-layout fix for ace_hz_em: the via generate rules (via_rule_fix.tcl)
# and the Via4 overlap removal, both as eco/ace_pdn_west.tcl now does them.
# Env: V_IN V_OUT G (repo)
source $::env(G)/librelane/classic/eco/ace_pdn_west.tcl
read_db $::env(V_IN)
set blk [ord::get_db_block]
set rules [dict create]
foreach v [$blk getVias] {
  if {[$v hasParams] && [$v getViaGenerateRule] ne "NULL"} { dict set rules [[[$v getViaParams] getCutLayer] getName] [$v getViaGenerateRule] }
}
foreach v [$blk getVias] {
  if {[string match ace_west_* [$v getName]] && [$v getViaGenerateRule] eq "NULL"} {
    $v setViaGenerateRule [dict get $rules [[[$v getViaParams] getCutLayer] getName]]
  }
}
lassign [ace_pdn_west::drop_overlapped_vias $blk] dv dc
puts "dropped $dv pdngen vias ($dc cuts)"
write_db  $::env(V_OUT)/grouper_soc_chip_core.odb
write_def $::env(V_OUT)/grouper_soc_chip_core.def
write_verilog $::env(V_OUT)/grouper_soc_chip_core.nl.v
