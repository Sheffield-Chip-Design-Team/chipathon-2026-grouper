# Generalised kingmohd's rip_int.tcl (reports/ace_hz_int_15_12_2026/scripts):
#  - delete every flow antenna diode within 0.6 um of a Metal2 PDN stripe column
#    (they short to the stripe edge: LVS net merged into VDD/VSS),
#  - rip and re-route those diodes' nets plus every signal net in the base run's
#    route DRC report,
#  - detailed route with Metal2 blockages at each stripe's own box, then drop them.
# Env: RIP_IN (odb), RIP_OUT (dir), RIP_DRC (route .drc report), ECO_TCL_DIR
read_db $::env(RIP_IN)
set block [ord::get_db_block]; set db [ord::get_db]; set dbu [$block getDbUnitsPerMicron]
set ko {20.44 25.48 110.60 115.64 200.76 205.80 290.92 295.96 381.08 386.12 471.24 476.28 561.40 566.44 651.56 656.60 741.72 746.76 831.88 836.92 922.04 927.08 1012.20 1017.24 1102.36 1107.40 1192.52 1197.56 1282.68 1287.72 1372.84 1377.88 1463.00 1468.04 1553.16 1558.20 }
source $::env(ECO_TCL_DIR)/grt_setup.tcl
global_route -start_incremental -allow_congestion

set nets {}
set f [open $::env(RIP_DRC)]; set txt [read $f]; close $f
foreach {- nm} [regexp -all -inline {net:(\S+)} $txt] {
  if {$nm in {VDD VSS}} continue
  lappend nets $nm
}
puts "nets from route DRC: [lsort -unique $nets]"

set nd 0
foreach i [$block getInsts] {
  if {[[$i getMaster] getName] ne "gf180mcu_fd_sc_mcu7t5v0__antenna"} continue
  set b [$i getBBox]; set x0 [expr [$b xMin]/double($dbu)]; set x1 [expr [$b xMax]/double($dbu)]
  foreach {a c} $ko { if {$x1 > $a - 0.6 && $x0 < $c + 0.6} {
    foreach it [$i getITerms] { set nn [$it getNet]; if {$nn ne "NULL" && [$nn getSigType] ni {POWER GROUND}} { lappend nets [$nn getName] }; $it disconnect }
    puts "rm [$i getName]"; incr nd; odb::dbInst_destroy $i; break } }
}
set nets [lsort -unique $nets]
puts "removed $nd diodes; ripping [llength $nets] nets"
set ripped {}
foreach nm $nets {
  set n [$block findNet $nm]
  if {$n eq "NULL"} { set n [$block findNet [string map {\\ ""} $nm]] }
  if {$n eq "NULL"} { puts "FATAL no net $nm"; exit 1 }
  set nm [$n getName]
  set w [$n getWire]; if {$w ne "NULL"} { odb::dbWire_destroy $w }
  set nn2 [odb::dbNet_create $block ${nm}_r]
  foreach itm [$n getITerms] { $itm disconnect; $itm connect $nn2 }
  foreach bt [$n getBTerms] { $bt connect $nn2 }
  odb::dbNet_destroy $n; $nn2 rename $nm; lappend ripped $nm; puts "rip $nm"
}
global_route -end_incremental -allow_congestion
if {[info exists ::env(RIP_JUMPER)]} { repair_antennas gf180mcu_fd_sc_mcu7t5v0__antenna -jumper_only -ratio_margin 20 -allow_congestion; puts "jumper repair done" }
foreach nm $ripped { set n [$block findNet $nm]; if {$n eq "NULL" || [llength [$n getGuides]] == 0} { puts "FATAL no guides $nm"; exit 1 } }
filler_placement {gf180mcu_fd_sc_mcu7t5v0__fillcap_* gf180mcu_fd_sc_mcu7t5v0__fill_*}
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VDD$} -power
add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^VNW$}
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VSS$} -ground
add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^VPW$}
global_connect
set m2 [[$db getTech] findLayer Metal2]; set obs {}
foreach bx {{20.44 19.30 25.48 1603.58} {110.60 15.38 115.64 1599.66} {200.76 552.42 205.80 725.50} {200.76 1265.86 205.80 1603.58} {290.92 548.50 295.96 729.42} {290.92 1269.78 295.96 1599.66} {381.08 552.42 386.12 725.50} {381.08 1265.86 386.12 1603.58} {471.24 548.50 476.28 729.42} {471.24 1269.78 476.28 1599.66} {561.40 552.42 566.44 725.50} {561.40 1265.86 566.44 1603.58} {651.56 548.50 656.60 729.42} {651.56 1269.78 656.60 1599.66} {741.72 552.42 746.76 725.50} {741.72 1265.86 746.76 1603.58} {831.88 548.50 836.92 729.42} {831.88 1269.78 836.92 1599.66} {922.04 552.42 927.08 725.50} {922.04 1265.86 927.08 1603.58} {1012.20 548.50 1017.24 729.42} {1012.20 1269.78 1017.24 1599.66} {1102.36 552.42 1107.40 725.50} {1102.36 1265.86 1107.40 1603.58} {1192.52 548.50 1197.56 729.42} {1192.52 1269.78 1197.56 1599.66} {1282.68 552.42 1287.72 725.50} {1282.68 1265.86 1287.72 1603.58} {1372.84 548.50 1377.88 729.42} {1372.84 1269.78 1377.88 1599.66} {1463.00 19.30 1468.04 1603.58} {1553.16 15.38 1558.20 1599.66} } { lassign $bx a y0 b y1; lappend obs [odb::dbObstruction_create $block $m2 [expr {round($a*$dbu)}] [expr {round($y0*$dbu)}] [expr {round($b*$dbu)}] [expr {round($y1*$dbu)}]] }
file mkdir $::env(RIP_OUT)
detailed_route -droute_end_iter 32 -or_seed 7 -verbose 1 -output_drc $::env(RIP_OUT)/drc.rpt
foreach ob $obs { odb::dbObstruction_destroy $ob }
set open 0
foreach nn [$block getNets] {
  if {[$nn getSigType] in {POWER GROUND}} continue
  if {[llength [$nn getITerms]] + [llength [$nn getBTerms]] >= 2 && [$nn getWire] eq "NULL"} { incr open; puts "OPEN [$nn getName]" } }
puts "nets without wire: $open"; if {$open} { exit 1 }
write_db $::env(RIP_OUT)/grouper_soc_chip_core.odb
