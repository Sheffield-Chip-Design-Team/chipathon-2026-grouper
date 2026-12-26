## The chip's JTAG pads and reset on Pmod JB, for the trace32 target.
## Pins from Digilent's Nexys-A7-100T-Master.xdc (github.com/Digilent/digilent-xdc).
## JB5 and JB11 are ground, JB6 and JB12 are 3.3 V (the probe's VREF).
set_property -dict { PACKAGE_PIN D14   IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports { JB_TMS }]; #IO_L1P_T0_AD0P_15 Sch=jb[1]
set_property -dict { PACKAGE_PIN F16   IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports { JB_TDI }]; #IO_L14N_T2_SRCC_15 Sch=jb[2]
set_property -dict { PACKAGE_PIN G16   IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 4 } [get_ports { JB_TDO }]; #IO_L13N_T2_MRCC_15 Sch=jb[3]
set_property -dict { PACKAGE_PIN H14   IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports { JB_RST_N }]; #IO_L15P_T2_DQS_15 Sch=jb[4]
## TCK is on the header's one clock-capable P pin.
set_property -dict { PACKAGE_PIN H16   IOSTANDARD LVCMOS33 PULLDOWN TRUE } [get_ports { JB_TCK }]; #IO_L13P_T2_MRCC_15 Sch=jb[10]

## Pmod JC: the QSPI Pmod on the SPI master (SW10 up). Same order as JA. 200 ohm
## in series on the board (schematic D.3, sheet 1). SD2 and SD3 are only pulled up.
set_property -dict { PACKAGE_PIN K1    IOSTANDARD LVCMOS33 DRIVE 4 } [get_ports { JC_CS_ROM }]; #IO_L23N_T3_35 Sch=jc[1]
set_property -dict { PACKAGE_PIN F6    IOSTANDARD LVCMOS33 DRIVE 4 PULLUP TRUE } [get_ports { JC_SIO[0] }]; #IO_L19N_T3_VREF_35 Sch=jc[2]
set_property -dict { PACKAGE_PIN J2    IOSTANDARD LVCMOS33 DRIVE 4 PULLUP TRUE } [get_ports { JC_SIO[1] }]; #IO_L22N_T3_35 Sch=jc[3]
set_property -dict { PACKAGE_PIN G6    IOSTANDARD LVCMOS33 DRIVE 4 } [get_ports { JC_SCK }]; #IO_L19P_T3_35 Sch=jc[4]
set_property -dict { PACKAGE_PIN E7    IOSTANDARD LVCMOS33 DRIVE 4 PULLUP TRUE } [get_ports { JC_SIO[2] }]; #IO_L6P_T0_35 Sch=jc[7]
set_property -dict { PACKAGE_PIN J3    IOSTANDARD LVCMOS33 DRIVE 4 PULLUP TRUE } [get_ports { JC_SIO[3] }]; #IO_L22P_T3_35 Sch=jc[8]
set_property -dict { PACKAGE_PIN J4    IOSTANDARD LVCMOS33 DRIVE 4 } [get_ports { JC_CS_RAM_A }]; #IO_L21P_T3_DQS_35 Sch=jc[9]
set_property -dict { PACKAGE_PIN E6    IOSTANDARD LVCMOS33 DRIVE 4 } [get_ports { JC_CS_RAM_B }]; #IO_L5P_T0_AD13P_35 Sch=jc[10]
