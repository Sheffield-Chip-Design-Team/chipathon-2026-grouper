# Program the first FPGA found over USB-JTAG.
#   vivado -mode batch -nojournal -nolog -source fpga/scripts/program.tcl -tclargs <file.bit>
set bit [lindex $argv 0]
if {$bit eq "" || ![file exists $bit]} { error "usage: -tclargs <bitstream.bit>" }
open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a100t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "program: $bit -> $dev"
close_hw_target
disconnect_hw_server
close_hw_manager
