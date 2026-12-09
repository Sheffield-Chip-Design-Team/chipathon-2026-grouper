`timescale 1 ps / 1 ps
// Zero-delay GLS stand-in for gf180mcu_ocd_ip_sram__sram1024x8m8wm1.
//
// The vendor model reads CEN/GWEN/WEN/A/D 100 ps after the clock edge and relies
// on real hold time. With no delays in the netlist those signals have already
// moved on, and writes are lost. This one uses the values from just before the
// edge (inputs delayed 1 ns), which is what silicon does when hold is met.
// It checks no timing: STA does that, and delay sims use the vendor model.
// For Icarus; under Verilator the input delays lose byte lane 0.
module gf180mcu_ocd_ip_sram__sram1024x8m8wm1 (
  input CLK, input CEN, input GWEN, input [7:0] WEN, input [9:0] A, input [7:0] D,
  output reg [7:0] Q
);
  reg [7:0] mem [0:1023];
  reg cen_d, gwen_d;
  reg [7:0] wen_d, d_d;
  reg [9:0] a_d;
  integer i;

  initial begin
    Q = 0; cen_d = 1; gwen_d = 1; wen_d = 8'hff; d_d = 0; a_d = 0;
    for (i = 0; i < 1024; i = i + 1) mem[i] = 0;
  end

  always @(CEN)  cen_d  <= #1000 CEN;
  always @(GWEN) gwen_d <= #1000 GWEN;
  always @(WEN)  wen_d  <= #1000 WEN;
  always @(A)    a_d    <= #1000 A;
  always @(D)    d_d    <= #1000 D;

  always @(posedge CLK) if (cen_d === 1'b0) begin
    if (gwen_d === 1'b0) mem[a_d] <= (mem[a_d] & wen_d) | (d_d & ~wen_d);
    else Q <= mem[a_d];
  end
endmodule
