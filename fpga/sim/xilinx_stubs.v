// Behavioural stand-ins for the Xilinx primitives the Nexys 4 DDR build uses,
// for Verilator lint and the cocotb test (fpga/sim/test_nexys4ddr.py) only.
// Vivado uses its own unisims; never add this file to the vivado target.
//
// Only the ports and parameters the build connects are modelled, with just
// enough behaviour for the SoC to run.

/* verilator lint_off DECLFILENAME */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off MULTIDRIVEN */

// 100 MHz in. CLKOUT0's period is a whole number of CLKIN1 half-periods: 5 at
// 40 MHz (two high, three low), 20 at 10 MHz. LOCKED after 32 edges.
module MMCME2_BASE #(
  parameter real    CLKIN1_PERIOD    = 10.0,
  parameter real    CLKFBOUT_MULT_F  = 10.0,
  parameter real    CLKOUT0_DIVIDE_F = 25.0,
  parameter integer DIVCLK_DIVIDE    = 1
) (
  input  wire CLKIN1, CLKFBIN, RST, PWRDWN,
  output reg  CLKOUT0,
  output wire CLKFBOUT, LOCKED,
  output wire CLKFBOUTB, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
              CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6
);
  reg [5:0] n = 6'd0;
  initial CLKOUT0 = 1'b0;
  localparam integer HALVES = $rtoi(2.0 * CLKOUT0_DIVIDE_F * DIVCLK_DIVIDE / CLKFBOUT_MULT_F);
  integer phase = 0;
  always @(CLKIN1) begin
    phase   = phase == HALVES - 1 ? 0 : phase + 1;
    CLKOUT0 = phase < HALVES / 2;
  end
  always @(posedge CLKIN1) if (!n[5]) n <= n + 6'd1;
  assign LOCKED   = n[5];
  assign CLKFBOUT = CLKIN1;
  assign {CLKFBOUTB, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
          CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6} = 11'b0;
endmodule

module BUFG (input wire I, output wire O);
  assign O = I;
endmodule

// Glitch-free gate: CE is taken while I is low.
module BUFGCE (input wire I, input wire CE, output wire O);
  reg en = 1'b0;
  always @(*) if (!I) en = CE;
  assign O = I & en;
endmodule

// No JTAG activity in simulation.
module BSCANE2 #(
  parameter integer JTAG_CHAIN = 1
) (
  output wire CAPTURE, DRCK, RESET, RUNTEST, SEL, SHIFT, TCK, TDI, TMS, UPDATE,
  input  wire TDO
);
  assign {CAPTURE, DRCK, RESET, RUNTEST, SEL, SHIFT, TCK, TDI, TMS, UPDATE} = 10'b0010000000;
endmodule

// RAMB18E1, port A only, READ/WRITE_WIDTH_A = 9 with the 8 data bits used,
// DOA_REG = 0, WRITE_MODE_A = NO_CHANGE (UG473): DOADO updates on an enabled
// read and holds through writes and while ENARDEN is low.
module RAMB18E1 #(
  parameter         RAM_MODE = "TDP",
  parameter integer READ_WIDTH_A = 9, WRITE_WIDTH_A = 9, READ_WIDTH_B = 0, WRITE_WIDTH_B = 0,
  parameter integer DOA_REG = 0, DOB_REG = 0,
  parameter         WRITE_MODE_A = "NO_CHANGE", WRITE_MODE_B = "WRITE_FIRST",
  parameter [17:0]  INIT_A = 18'h0, SRVAL_A = 18'h0,
  parameter         RSTREG_PRIORITY_A = "RSTREG",
  parameter         RDADDR_COLLISION_HWCONFIG = "DELAYED_WRITE",
  parameter         SIM_COLLISION_CHECK = "NONE",
  parameter         SIM_DEVICE = "7SERIES"
) (
  input  wire        CLKARDCLK, ENARDEN, REGCEAREGCE, RSTRAMARSTRAM, RSTREGARSTREG,
  input  wire [1:0]  WEA,
  input  wire [13:0] ADDRARDADDR,
  input  wire [15:0] DIADI,
  input  wire [1:0]  DIPADIP,
  output reg  [15:0] DOADO,
  output wire [1:0]  DOPADOP,
  input  wire        CLKBWRCLK, ENBWREN, REGCEB, RSTRAMB, RSTREGB,
  input  wire [3:0]  WEBWE,
  input  wire [13:0] ADDRBWRADDR,
  input  wire [15:0] DIBDI,
  input  wire [1:0]  DIPBDIP,
  output wire [15:0] DOBDO,
  output wire [1:0]  DOPBDOP
);
  reg [7:0] mem [0:2047];
  integer i;
  initial begin
    for (i = 0; i < 2048; i = i + 1) mem[i] = 8'h00;
    DOADO = 16'h0;
  end
  wire [10:0] a = ADDRARDADDR[13:3];
  always @(posedge CLKARDCLK)
    if (ENARDEN) begin
      if (WEA[0]) mem[a] <= DIADI[7:0];
      else        DOADO  <= {8'h00, mem[a]};
    end
  assign DOPADOP = 2'b0;
  assign DOBDO   = 16'h0;
  assign DOPBDOP = 2'b0;
endmodule
