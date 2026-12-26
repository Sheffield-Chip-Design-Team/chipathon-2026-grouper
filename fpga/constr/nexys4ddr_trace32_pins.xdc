## The chip's JTAG pads and reset on Pmod JB, for the trace32 target.
## Pins from Digilent's Nexys-A7-100T-Master.xdc (github.com/Digilent/digilent-xdc).
## JB5 and JB11 are ground, JB6 and JB12 are 3.3 V (the probe's VREF).
set_property -dict { PACKAGE_PIN D14   IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports { JB_TMS }]; #IO_L1P_T0_AD0P_15 Sch=jb[1]
set_property -dict { PACKAGE_PIN F16   IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports { JB_TDI }]; #IO_L14N_T2_SRCC_15 Sch=jb[2]
set_property -dict { PACKAGE_PIN G16   IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 4 } [get_ports { JB_TDO }]; #IO_L13N_T2_MRCC_15 Sch=jb[3]
set_property -dict { PACKAGE_PIN H14   IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports { JB_RST_N }]; #IO_L15P_T2_DQS_15 Sch=jb[4]
## TCK is on the header's one clock-capable P pin.
set_property -dict { PACKAGE_PIN H16   IOSTANDARD LVCMOS33 PULLDOWN TRUE } [get_ports { JB_TCK }]; #IO_L13P_T2_MRCC_15 Sch=jb[10]
