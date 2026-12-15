# Post-write_bitstream hook (installed by vivado_hooks.tcl). Runs inside the
# impl run with the routed design open, and writes next to the bitstream:
#
#   grouper_nexys4ddr.mmi        memory map for updatemem (-proc ram)
#   grouper_nexys4ddr_brams.txt  "k cell LOC" for the eight RAM block RAMs
#
# RAM: two banks x four byte lanes. gen_sram[k] = lane k%4 of bank k/4; bank 0
# is bytes 0x0000-0x0FFF, bank 1 0x1000-0x1FFF. See fpga/sw/fpga_mem.py.

set out_dir [pwd]
set brams [dict create]
foreach c [get_cells -hierarchical -filter {REF_NAME == RAMB18E1}] {
    if {[regexp {gen_sram\[(\d)\]} $c -> k] && [string match "*u_ramb18" $c]} {
        dict set brams $k [list $c [get_property LOC $c]]
    }
}
if {[dict size $brams] != 8} {
    puts "write_mmi: ERROR expected 8 RAM block RAMs, found [dict size $brams]"
    return
}

set f [open [file join $out_dir grouper_nexys4ddr_brams.txt] w]
for {set k 0} {$k < 8} {incr k} {
    lassign [dict get $brams $k] cell loc
    puts $f "$k $cell $loc"
    puts "write_mmi: gen_sram\[$k\] (bank [expr {$k / 4}], bits [expr {($k % 4) * 8 + 7}]:[expr {($k % 4) * 8}]) at $loc"
}
close $f

set part [get_property PART [current_design]]
set f [open [file join $out_dir grouper_nexys4ddr.mmi] w]
puts $f {<?xml version="1.0" encoding="UTF-8"?>}
puts $f {<MemInfo Version="1" Minor="0">}
puts $f {  <Processor Endianness="Little" InstPath="ram">}
puts $f {    <AddressSpace Name="ram" Begin="0" End="8191">}
for {set bank 0} {$bank < 2} {incr bank} {
    puts $f "      <BusBlock>"
    for {set lane 3} {$lane >= 0} {incr lane -1} {
        set loc [lindex [dict get $brams [expr {$bank * 4 + $lane}]] 1]
        regsub {^RAMB18_} $loc {} placement
        puts $f "        <BitLane MemType=\"RAMB18\" Placement=\"$placement\">"
        puts $f "          <DataWidth MSB=\"[expr {$lane * 8 + 7}]\" LSB=\"[expr {$lane * 8}]\"/>"
        puts $f "          <AddressRange Begin=\"0\" End=\"1023\"/>"
        puts $f "          <Parity ON=\"false\" NumBits=\"0\"/>"
        puts $f "        </BitLane>"
    }
    puts $f "      </BusBlock>"
}
puts $f {    </AddressSpace>}
puts $f {  </Processor>}
puts $f {  <Config>}
puts $f "    <Option Name=\"Part\" Val=\"$part\"/>"
puts $f {  </Config>}
puts $f {  <DRC>}
puts $f {    <Rule Name="RDADDRCHANGE" Val="false"/>}
puts $f {  </DRC>}
puts $f {</MemInfo>}
close $f
puts "write_mmi: wrote [file join $out_dir grouper_nexys4ddr.mmi]"
