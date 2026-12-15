## GrouperSoC on the Nexys 4 DDR: timing.

# 100 MHz board oscillator. The MMCM output (50 MHz SoC clock) is derived by Vivado.
create_clock -add -name clk100 -period 10.000 -waveform {0 5} [get_ports CLK100MHZ]

# RISC-V debug tunnelled through the FPGA TAP (BSCANE2 in hazard3_xilinx7_jtag_dtm).
# The FTDI probe runs TCK well below 30 MHz; constrain as 30 MHz.
create_clock -add -name tck -period 33.333 [get_pins -hierarchical -filter {NAME =~ *u_dtm/bscan_dtmcs/TCK}]

# TCK <-> SoC clock crossings are handled by the DTM's own CDC (as in Hazard3's
# example_soc/synth_vivado/constraints_timing.xdc): bound the data paths, nothing more.
set_max_delay -datapath_only -from [get_clocks tck] -to [get_clocks -of_objects [get_pins u_mmcm/CLKOUT0]] 20.000
set_max_delay -datapath_only -from [get_clocks -of_objects [get_pins u_mmcm/CLKOUT0]] -to [get_clocks tck] 33.333

# Board I/O is asynchronous to the SoC clock (switches, buttons, UART, mic data,
# accelerometer MISO) or slow-moving status (LEDs, display). All inputs go through
# the SoC's own GPIO synchronisers or the UART receiver's.
set_false_path -from [get_ports {CPU_RESETN SW[*] BTN* UART_TXD_IN ACL_MISO M_DATA}]
set_false_path -to   [get_ports {LED[*] LED16_* LED17_* CA CB CC CD CE CF CG DP AN[*] UART_RXD_OUT ACL_* M_CLK M_LRSEL}]
