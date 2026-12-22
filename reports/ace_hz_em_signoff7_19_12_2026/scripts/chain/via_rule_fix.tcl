# Give the ace_west_* cut-array vias (ace_pdn_west.tcl) the generate rule of a
# pdngen via on the same cut layer. Their params and boxes stay as they are;
# with a rule set, write_def emits "+ VIARULE ViaN_GEN_HH ... ROWCOL" instead
# of raw RECTs, which Magic's DEF reader mis-reads (17193 XOR differences).
# Env: V_IN V_OUT
read_db $::env(V_IN)
set block [ord::get_db_block]
set rules [dict create]
foreach v [$block getVias] {
  if {[$v hasParams] && [$v getViaGenerateRule] ne "NULL"} {
    dict set rules [[[$v getViaParams] getCutLayer] getName] [$v getViaGenerateRule]
  }
}
set n 0
foreach v [$block getVias] {
  if {![string match ace_west_* [$v getName]]} continue
  set cl [[[$v getViaParams] getCutLayer] getName]
  set r [dict get $rules $cl]
  $v setViaGenerateRule $r
  puts "[$v getName]: rule [$r getName], boxes [llength [$v getBoxes]]"
  incr n
}
puts "fixed $n vias"
write_db  $::env(V_OUT)/grouper_soc_chip_core.odb
write_def $::env(V_OUT)/grouper_soc_chip_core.def
write_verilog $::env(V_OUT)/grouper_soc_chip_core.nl.v
