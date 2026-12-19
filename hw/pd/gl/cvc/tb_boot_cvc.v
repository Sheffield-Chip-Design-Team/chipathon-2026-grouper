// Plain-Verilog boot test of the hardened grouper_soc_chip_core for OSS CVC.
//
// cocotb has no CVC support, so this is the GLS boot-greeting test
// (hw/tb/top/test_chip_core_gl.py::test_boot_greeting) written in Verilog:
// 10 MHz clock, JTAG idle, reset, then the ROM bootloader must print "hi" on
// uart_tx_OUT at 19200 baud within 20 ms.
//
// Unlike the Icarus runs, CVC annotates the whole SDF: the INTERCONNECT (wire)
// delays and the SRAM macro's per-bit CLK->Q arcs are kept. Every $setup/$hold
// check in the cell and SRAM models is live, and the run counts what they report.
//
// +define+SDF_FILE="<path>" turns on the delay simulation. +define+CLK_NS_OVERRIDE=20
// +define+STOP_NS=200000 is the negative control: the checks must report violations.

`timescale 1ns/1ps
module tb_boot_cvc;
`ifdef CLK_NS_OVERRIDE
  localparam real CLK_NS = `CLK_NS_OVERRIDE;   // negative control: too fast on purpose
`else
  localparam real CLK_NS = 100.0;
`endif
  localparam real BIT_NS = 1.0e9 / 19200.0;

  reg clk = 1'b0, rst_n = 1'b1, uart_rx = 1'b1;
  reg jtag_tck = 1'b0, jtag_tms = 1'b1, jtag_tdi = 1'b1;
  wire uart_tx, jtag_tdo;

  grouper_soc_chip_core u_core (
    .clk(clk), .rst_n(rst_n), .uart_rx(uart_rx),
    .uart_tx_OUT(uart_tx), .uart_tx_IN(uart_tx),
    .jtag_tck(jtag_tck), .jtag_tms(jtag_tms), .jtag_tdi(jtag_tdi),
    .jtag_tdo_OUT(jtag_tdo), .jtag_tdo_IN(jtag_tdo),
    .gpio_0_IN(1'b0),  .gpio_1_IN(1'b0),  .gpio_2_IN(1'b0),  .gpio_3_IN(1'b0),
    .gpio_4_IN(1'b0),  .gpio_5_IN(1'b0),  .gpio_6_IN(1'b0),  .gpio_7_IN(1'b0),
    .gpio_8_IN(1'b0),  .gpio_9_IN(1'b0),  .gpio_10_IN(1'b0), .gpio_11_IN(1'b0),
    .gpio_12_IN(1'b0), .gpio_13_IN(1'b0), .gpio_14_IN(1'b0), .gpio_15_IN(1'b0),
    .gpio_16_IN(1'b0), .gpio_17_IN(1'b0), .gpio_18_IN(1'b0), .gpio_19_IN(1'b0)
  );

  always #(CLK_NS / 2) clk = ~clk;

`ifdef SDF_FILE
  initial $sdf_annotate(`SDF_FILE, u_core);
`endif

  // UART receiver: sample mid-bit, 8N1.
  reg [8*8-1:0] got = 0;
  integer nchar = 0, i;
  reg [7:0] ch;
  initial begin
    @(posedge rst_n);
    forever begin
      @(negedge uart_tx);
      #(BIT_NS * 1.5);
      for (i = 0; i < 8; i = i + 1) begin
        ch[i] = uart_tx;
        #(BIT_NS);
      end
      if (uart_tx !== 1'b1) $display("%t UART framing error after 0x%02h", $time, ch);
      $display("%t uart_tx => 0x%02h '%c'", $time, ch, ch);
      got = {got[8*7-1:0], ch};
      nchar = nchar + 1;
    end
  end

  initial begin
    #1 rst_n = 1'b0;
    #123;
    @(posedge clk) rst_n = 1'b1;
    #200;
    if (uart_tx !== 1'b1) $display("FAIL: uart_tx not idle high after reset (%b)", uart_tx);
    fork : wait_greeting
      begin
        wait (nchar >= 2 && got[15:0] == "hi");
        $display("PASS: greeting \"hi\" at %t", $time);
        disable wait_greeting;
      end
      begin
`ifdef STOP_NS
        #(`STOP_NS);
`else
        #20_000_000;
`endif
        $display("FAIL: no greeting in 20 ms (%0d chars received)", nchar);
        disable wait_greeting;
      end
    join
    $finish;
  end
endmodule
