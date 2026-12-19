# vivado -mode batch -source fpga/build.tcl   (from repo root)
set root [file normalize [file join [file dirname [info script]] ..]]
set out  $root/fpga/out
if {[info exists ::env(FPGA_OUT)]} { set out [file normalize $::env(FPGA_OUT)] }
# SoC clock = 800 MHz / FPGA_CLK_DIV (80 -> 10 MHz, 40 -> 20 MHz). Run from $out.
set clk_div 80
if {[info exists ::env(FPGA_CLK_DIV)]} { set clk_div $::env(FPGA_CLK_DIV) }
file mkdir $out
create_project -in_memory -part xc7a100tcsg324-1
set_property verilog_define {FPGA FPGA_BSCAN} [current_fileset]
set_property include_dirs [list $root/ip/hazard3/hdl $root/sw/boot] [current_fileset]
set sv {}
foreach d {ahb3lite common uart gpio qspi spi_m interconnect debug ram} {
  foreach f [glob -nocomplain $root/hw/rtl/$d/*.sv $root/hw/rtl/$d/*.v] { lappend sv $f }
}
# The SRAM macro is one RAMB18 each (fpga/sram1024x8_ramb18.v) in place of the
# generic model, which Vivado maps to LUT RAM. Same module name: include one.
set sv [lsearch -all -inline -not -glob $sv */gf180mcu_ocd_sram_1024x8m8wm1_rtl_model.v]
lappend sv $root/fpga/sram1024x8_ramb18.v
# package first
set sv [concat [list $root/hw/rtl/ahb3lite/ahb3lite_pkg.sv] [lsearch -all -inline -not -exact $sv $root/hw/rtl/ahb3lite/ahb3lite_pkg.sv]]
lappend sv $root/hw/rtl/spi_s/ahb_spi_s_regs.sv
foreach f [glob $root/hw/rtl/*.sv] { lappend sv $f }
lappend sv $root/hw/pd/wrappers/gf180mcu_rst_buf_wrapper.sv $root/hw/pd/gl/gf180mcu_rst_buf_gl_model.v \
  $root/hw/pd/wrappers/gf180mcu_ocd_sram_1024x8m8wm1_wrapper.sv $root/fpga/arty_top.sv
foreach f [glob -nocomplain $root/fpga/hazard3_bscane2_jtag_dtm.v $root/ip/hazard3/hdl/*.v $root/ip/hazard3/hdl/arith/*.v $root/ip/hazard3/hdl/debug/*/*.v] {
  if {![string match *2port* $f]} { lappend sv $f } }
foreach f $sv { if {[string match *.sv $f]} {read_verilog -sv $f} else {read_verilog $f} }
file copy -force $root/sw/boot/boot.hex $out/boot.hex
read_xdc $root/fpga/arty.xdc
synth_design -top arty_top -part xc7a100tcsg324-1 -verilog_define FPGA -verilog_define FPGA_BSCAN \
  -generic CLK_DIVIDE=$clk_div.0
opt_design; place_design; route_design
report_timing_summary -file $out/timing.rpt
report_utilization -file $out/util.rpt
write_bitstream -force $out/arty_grouper.bit
