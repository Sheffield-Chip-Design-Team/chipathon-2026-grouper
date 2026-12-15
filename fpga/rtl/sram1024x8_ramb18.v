// FPGA model of the gf180mcu_ocd_ip_sram__sram1024x8m8wm1 macro: one explicitly
// instantiated RAMB18E1 per macro, so the eight RAM byte lanes are eight named
// block RAMs that Vivado's updatemem can rewrite in a finished bitstream
// (fpga/scripts/write_mmi.tcl, fpga/sw/preload.py).
//
// Instance path, as write_mmi.tcl expects it:
//   ...u_ram_ss/gen_macro_ram.gen_sram[k].u_wrapper/u_sram_macro/u_ramb18
// gen_sram[k] holds byte lane k % 4 of bank k / 4 (hw/rtl/ram_ss.sv).
//
// Same module name and ports as the macro, so it replaces both the vendor and
// the generic model (hw/rtl/ram/sram.core) - a build includes exactly one.
//
// Macro semantics kept:
//   - Q is registered: valid the cycle after a read (DOA_REG = 0).
//   - Q holds while CEN = 1 (the RAM is not enabled).
//   - Q holds through a write (WRITE_MODE_A = NO_CHANGE).
//   - A "write" with every WEN bit high touches nothing and Q holds, so the RAM
//     is not enabled for it at all.
// WEN is per bit on the macro; ram_ss only ever drives all 8 bits alike
// ({8{~wstrb}}), so bit 0 stands for the byte.

`default_nettype none

/* verilator lint_off DECLFILENAME */
module gf180mcu_ocd_ip_sram__sram1024x8m8wm1 (
`ifdef USE_POWER_PINS
  inout  wire        VDD,
  inout  wire        VSS,
`endif
  input  wire        CLK,
  input  wire        CEN,
  input  wire        GWEN,
  input  wire [7:0]  WEN,
  input  wire [9:0]  A,
  input  wire [7:0]  D,
  output wire [7:0]  Q
);

  wire is_write = ~GWEN;
  wire no_lanes = &WEN;
  wire en       = ~CEN & ~(is_write & no_lanes);
  wire we       = is_write & ~WEN[0];

  wire [15:0] do_a;
  assign Q = do_a[7:0];

  RAMB18E1 #(
    .RAM_MODE            ("TDP"),
    .READ_WIDTH_A        (9),       // 2048 x 9; addresses 0-1023 used
    .WRITE_WIDTH_A       (9),
    .READ_WIDTH_B        (0),
    .WRITE_WIDTH_B       (0),
    .DOA_REG             (0),
    .DOB_REG             (0),
    .WRITE_MODE_A        ("NO_CHANGE"),
    .WRITE_MODE_B        ("WRITE_FIRST"),
    .INIT_A              (18'h0),
    .SRVAL_A             (18'h0),
    .RSTREG_PRIORITY_A   ("RSTREG"),
    .RDADDR_COLLISION_HWCONFIG ("DELAYED_WRITE"),
    .SIM_COLLISION_CHECK ("NONE"),
    .SIM_DEVICE          ("7SERIES")
  ) u_ramb18 (
    // Port A: the macro's single port
    .CLKARDCLK     (CLK),
    .ENARDEN       (en),
    .REGCEAREGCE   (1'b0),
    .RSTRAMARSTRAM (1'b0),
    .RSTREGARSTREG (1'b0),
    .WEA           ({2{we}}),
    .ADDRARDADDR   ({1'b0, A, 3'b000}),   // x9: address bits [13:3]
    .DIADI         ({8'h00, D}),
    .DIPADIP       (2'b00),
    .DOADO         (do_a),
    .DOPADOP       (),
    // Port B: unused
    .CLKBWRCLK     (1'b0),
    .ENBWREN       (1'b0),
    .REGCEB        (1'b0),
    .RSTRAMB       (1'b0),
    .RSTREGB       (1'b0),
    .WEBWE         (4'b0000),
    .ADDRBWRADDR   (14'h0),
    .DIBDI         (16'h0),
    .DIPBDIP       (2'b00),
    .DOBDO         (),
    .DOPBDOP       ()
  );

endmodule
/* verilator lint_on DECLFILENAME */

`default_nettype wire
