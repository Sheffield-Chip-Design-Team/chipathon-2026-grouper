// One solver-step delay for multiclock formal: q is d from the previous step, 0 at step 0.
// Fixed 64 bits so yosys-slang can treat it as an extern module (no parameters).
// Read with read_verilog -formal ($global_clock), not read_slang.
module fv_gdelay (input wire [63:0] d, output reg [63:0] q);
  initial q = 64'd0;
  always @($global_clock) q <= d;
endmodule
