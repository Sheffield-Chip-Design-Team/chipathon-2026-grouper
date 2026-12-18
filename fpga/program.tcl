open_hw_manager
connect_hw_server
open_hw_target
set d [lindex [get_hw_devices xc7a100t_0] 0]
current_hw_device $d
set_property PROGRAM.FILE [lindex $argv 0] $d
program_hw_devices $d
