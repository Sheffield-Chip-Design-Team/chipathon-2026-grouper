// Directed test for #53: ROM words past the boot image read 0 (an illegal
// instruction), including aliases above the image. Run from sw/boot/ after
// sw/scripts/build_bootloader.sh:
//   iverilog -g2012 -I. -o rom.vvp ../../hw/tb/rom_ss/tb_rom_ss.sv ../../hw/rtl/rom_ss.sv && vvp -n rom.vvp
// Add -DROM_INIT_CONST to check the form synthesis uses.
module tb_rom_ss;
  `include "boot.meta.vh"
  localparam int AW = 8;
  logic clk = 0, rd = 1;
  logic [AW-1:0] a;
  logic [31:0] q;
  logic [31:0] ref_mem [0:MEM_WORDS-1];
  int err = 0;

  rom_ss #(.ADDR_WIDTH(AW)) dut (.clk(clk), .rom_addr(a), .rom_read(rd), .rom_rdata(q));
  always #5 clk = ~clk;

  task automatic chk(input int x, input logic [31:0] e);
    a = AW'(x);
    @(posedge clk); #1;
    if (q !== e) begin $display("FAIL addr=%0d q=%h exp=%h", x, q, e); err++; end
  endtask

  initial begin
    $readmemh("boot.hex", ref_mem);
    chk(0, ref_mem[0]);
    chk(MEM_WORDS - 1, ref_mem[MEM_WORDS-1]);
    for (int x = MEM_WORDS; x < 2**AW; x++) chk(x, '0);
    if (err) $display("RESULT FAIL (%0d)", err); else $display("RESULT PASS");
    $finish;
  end
endmodule
