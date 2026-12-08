// RAM
//
// One 1024x8 SRAM macro per byte lane per bank. ADDR_WIDTH = 10 is one bank
// (4 KiB, four macros); each extra address bit doubles the bank count, so
// ADDR_WIDTH = 11 is 8 KiB on eight macros (the RAM_8K define in digital_ss).
// The macro instances are gen_sram[bank*4 + lane], so bank 0 keeps the
// gen_sram[0..3] names the testbench backdoor (test_soc.py) reaches into.
module ram_ss #(
  parameter int ADDR_WIDTH = 10,
  parameter bit USE_MACRO_RAM = 1
) (
  input  logic                  clk,
  input  logic [ADDR_WIDTH-1:0] ram_addr,
  input  logic                  ram_read,
  input  logic                  ram_write,
  input  logic [31:0]           ram_wdata,
  input  logic [3:0]            ram_wstrb,
  output logic [31:0]           ram_rdata
);

  localparam int MEM_WORDS = 2**ADDR_WIDTH;
  localparam int MACRO_AW  = 10;                       // sram1024x8: 10 address bits
  localparam int NUM_BANKS = 2**(ADDR_WIDTH - MACRO_AW);
  localparam int BANK_AW   = (NUM_BANKS > 1) ? $clog2(NUM_BANKS) : 1;

  generate
    if (USE_MACRO_RAM) begin : gen_macro_ram

      logic [BANK_AW-1:0] bank;       // bank the current access addresses
      logic [BANK_AW-1:0] rd_bank_r;  // bank whose Q holds the last read
      logic [31:0]        bank_q [NUM_BANKS];

      if (NUM_BANKS > 1) begin : gen_bank_sel
        assign bank = ram_addr[ADDR_WIDTH-1 -: BANK_AW];

        // The macros register Q on the read edge, so the read mux follows the
        // bank that edge sampled, not the address presented now. Only a read
        // moves it: a write to the other bank leaves this bank's Q (the last
        // read's data) where it was.
        always_ff @(posedge clk)
          if (ram_read)
            rd_bank_r <= bank;
      end else begin : gen_one_bank
        assign bank      = '0;
        assign rd_bank_r = '0;
      end

      for (genvar j = 0; j < 4 * NUM_BANKS; j++) begin : gen_sram
        localparam int LANE = j % 4;
        localparam int BANK = j / 4;

        sram1024x8_wrapper u_wrapper (
          .CLK  (clk),
          .CEN  (~((ram_read || ram_write) && (bank == BANK_AW'(BANK)))),
          .GWEN (~ram_write),
          .WEN  ({8{~ram_wstrb[LANE]}}),  // WEN is active low, one bit per D bit
          .A    (ram_addr[MACRO_AW-1:0]),
          .D    (ram_wdata[LANE*8 +: 8]),
          .Q    (bank_q[BANK][LANE*8 +: 8])
        );
      end

      assign ram_rdata = bank_q[rd_bank_r];

    end else begin : gen_ff_ram

      // Memory Array
      logic [31:0] memory [0:MEM_WORDS-1];

      // Write Port
      always_ff @(posedge clk)
        if (ram_write)
          for (int i = 0; i < 4; i++)
            if (ram_wstrb[i])
              memory[ram_addr][i*8 +: 8] <= ram_wdata[i*8 +: 8];

      // Read Port
      always_ff @(posedge clk)
        if (ram_read)
          ram_rdata <= memory[ram_addr];
    end
  endgenerate

endmodule
