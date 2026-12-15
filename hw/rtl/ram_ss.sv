// RAM: 8 KiB as two banks of four 1024 x 8 macros, one macro per byte lane.
// gen_sram[k] holds byte lane k % 4 of bank k / 4.
module ram_ss #(
  parameter int ADDR_WIDTH = 11
) (
  input  logic                  clk,
  input  logic [ADDR_WIDTH-1:0] ram_addr,
  input  logic                  ram_read,
  input  logic                  ram_write,
  input  logic [31:0]           ram_wdata,
  input  logic [3:0]            ram_wstrb,
  output logic [31:0]           ram_rdata
);

  if (ADDR_WIDTH != 11) begin : gen_bad_width
    $error("ram_ss is wired for ADDR_WIDTH = 11 (8 KiB)");
  end

  logic        bank_rd;        // bank of the last read: selects rdata
  logic [31:0] bank_q [0:1];

  always_ff @(posedge clk)
    if (ram_read) bank_rd <= ram_addr[10];

  generate
    begin : gen_macro_ram
      for (genvar k = 0; k < 8; k++) begin : gen_sram
        sram1024x8_wrapper u_wrapper (
          .CLK  (clk),
          .CEN  (~((ram_read || ram_write) && (ram_addr[10] == (k >= 4)))),
          .GWEN (~ram_write),
          .WEN  ({8{~ram_wstrb[k % 4]}}),  // WEN is active low, one bit per D bit
          .A    (ram_addr[9:0]),
          .D    (ram_wdata[(k % 4)*8 +: 8]),
          .Q    (bank_q[k / 4][(k % 4)*8 +: 8])
        );
      end
    end
  endgenerate

  assign ram_rdata = bank_q[bank_rd];

endmodule
