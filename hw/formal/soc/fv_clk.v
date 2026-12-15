// Free-running clock for multiclock formal: toggles on every solver step.
// Read with read_verilog -formal ($global_clock), not read_slang.
module fv_clk (output reg clk);
  initial clk = 1'b0;
  always @($global_clock) clk <= !clk;
endmodule
