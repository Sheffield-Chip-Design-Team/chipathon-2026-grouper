# Add (CAP="llx lly urx ury maxdensity%") or remove (CAP="") placement density caps.
read_db $::env(CAP_ODB)
set block [ord::get_db_block]; set dbu [$block getDbUnitsPerMicron]
if {$::env(CAP) eq ""} {
  set n 0; foreach b [$block getBlockages] { if {[$b getMaxDensity] > 0} { odb::dbBlockage_destroy $b; incr n } }; puts "CAP removed $n"
} else { foreach {a b c d m} $::env(CAP) {
  set k [odb::dbBlockage_create $block {*}[lmap v [list $a $b $c $d] {expr {round($v*$dbu)}}]]
  $k setMaxDensity $m; puts "CAP $a $b $c $d at [$k getMaxDensity]" } }
write_db $::env(CAP_OUT)
