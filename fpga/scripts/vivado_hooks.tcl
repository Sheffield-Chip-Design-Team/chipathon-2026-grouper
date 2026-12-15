# Sourced by the FuseSoC/Edalize Vivado project script (a tclSource file in
# fpga/grouper_nexys4ddr.core). Hooks write_mmi.tcl onto the implementation
# run, so every bitstream comes with the memory map preload.py needs.
set _hooks_dir [file dirname [file normalize [info script]]]
set_property STEPS.WRITE_BITSTREAM.TCL.POST [file join $_hooks_dir write_mmi.tcl] [get_runs impl_1]
puts "vivado_hooks: write_mmi.tcl will run after write_bitstream"
