## GrouperSoC on the Nexys 4 DDR, trace32 target: timing. SoC clock 10 MHz.

create_clock -add -name clk100 -period 10.000 -waveform {0 5} [get_ports CLK100MHZ]

# jtag_tck is a 100 ns clock, as in the chip's sign-off. Run it at 1 MHz.
create_clock -add -name tck -period 100.000 [get_ports JB_TCK]

# The probe changes TMS and TDI on TCK falling and samples TDO on TCK rising.
set_input_delay  -clock tck -clock_fall -max 20.000 [get_ports {JB_TMS JB_TDI}]
set_input_delay  -clock tck -clock_fall -min  0.000 [get_ports {JB_TMS JB_TDI}]
set_output_delay -clock tck -max 20.000 [get_ports JB_TDO]
set_output_delay -clock tck -min  0.000 [get_ports JB_TDO]

# TCK <-> SoC clock: the DTM's own CDC. Bound the data paths, nothing more.
set soc_clk [get_clocks -of_objects [get_pins u_mmcm/CLKOUT0]]
set_max_delay -datapath_only -from [get_clocks tck] -to $soc_clk 50.000
set_max_delay -datapath_only -from $soc_clk -to [get_clocks tck] 50.000

set_false_path -from [get_ports {CPU_RESETN JB_RST_N SW[*] BTN* UART_TXD_IN ACL_MISO M_DATA}]
set_false_path -to   [get_ports {LED[*] LED16_* LED17_* CA CB CC CD CE CF CG DP AN[*] UART_RXD_OUT ACL_* M_CLK M_LRSEL}]

# QSPI Pmod: one HCLK (100 ns) from SCK falling to the sample. 12 ns of it is
# outside the FPGA (nexys4ddr_timing.xdc); 30 + 30 inside leaves plenty.
set_max_delay -datapath_only -from $soc_clk -to [get_ports {JA_SCK JA_SIO[*] JA_CS_ROM JA_CS_RAM_A}] 30.000
set_max_delay -datapath_only -from [get_ports {JA_SIO[*]}] -to $soc_clk 30.000
set_false_path -to [get_ports JA_CS_RAM_B]

# SPI master on JC: SCK is SoC clock / 4, so half a period is 200 ns.
set_max_delay -datapath_only -from $soc_clk -to [get_ports {JC_SCK JC_SIO[0] JC_CS_RAM_A}] 30.000
set_max_delay -datapath_only -from [get_ports {JC_SIO[1]}] -to $soc_clk 30.000
set_false_path -to [get_ports {JC_CS_ROM JC_CS_RAM_B}]
