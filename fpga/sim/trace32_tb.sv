// The trace32 board build under the SoC's own port names, so that the chip's bench
// tests (hw/tb/top/test_bringup.py) drive it unchanged: JTAG and reset arrive
// through header JB. `clk` is only the tests' time base; the SoC's clock comes
// from the MMCM stand-in. gpio_in is not used: the pads belong to the board.
`timescale 1ns/1ps
module trace32_tb (
  input  wire        clk, async_rst_n,
  input  wire        jtag_tck, jtag_tms, jtag_tdi,
  output wire        jtag_tdo,
  input  wire        uart_rx,
  output wire        uart_tx,
  input  wire [19:0] gpio_in,
  output wire [19:0] gpio_out, gpio_oe,
  input  wire        loop,          // SW12: fixture B
  input  wire        btnl,          // pad 17
  input  wire        spi_ext,       // SW11: the SPI slave on JA
  input  wire        ext_ss, ext_sck, ext_mosi,
  output wire        ext_miso, ext_attn,
  input  wire        spi_mem,       // SW10: the SPI master on JC
  input  wire        jc_miso,
  output wire        jc_cs, jc_sck, jc_mosi, jc_cs_other
);
  reg clk100 = 1'b0;
  always #5 clk100 = ~clk100;

  wire [3:0] sio;
  assign sio[2:0] = spi_ext ? {ext_mosi, ext_sck, ext_ss} : 3'bzzz;
  assign ext_miso = sio[3];
  wire [3:0] jc_sio;
  wire       jc_cs_rom, jc_cs_b;
  assign jc_sio[1]   = jc_cs ? 1'bz : jc_miso;
  assign jc_mosi     = jc_sio[0];
  assign jc_cs_other = jc_cs_rom & jc_cs_b;
  wire [7:0] an;
  wire [15:0] led;
  // SW13 up: no Pmod in JA
  grouper_nexys4ddr_top u_board (
    .CLK100MHZ(clk100), .CPU_RESETN(1'b1), .SW({2'b00, 1'b1, loop, spi_ext, spi_mem, 10'h000}),
    .BTNU(1'b0), .BTNL(btnl), .BTNR(1'b0), .BTND(1'b0), .LED(led),
    .LED16_R(), .LED16_G(), .LED16_B(), .LED17_R(), .LED17_G(), .LED17_B(),
    .CA(), .CB(), .CC(), .CD(), .CE(), .CF(), .CG(), .DP(), .AN(an),
    .UART_TXD_IN(uart_rx), .UART_RXD_OUT(uart_tx),
    .ACL_MISO(1'b0), .ACL_MOSI(), .ACL_SCLK(), .ACL_CSN(), .M_CLK(), .M_DATA(1'b0), .M_LRSEL(),
    .JA_CS_ROM(), .JA_SIO(sio), .JA_SCK(ext_attn), .JA_CS_RAM_A(), .JA_CS_RAM_B(),
    .JB_TMS(jtag_tms), .JB_TDI(jtag_tdi), .JB_TDO(jtag_tdo), .JB_RST_N(async_rst_n), .JB_TCK(jtag_tck),
    .JC_CS_ROM(jc_cs_rom), .JC_SIO(jc_sio), .JC_SCK(jc_sck), .JC_CS_RAM_A(jc_cs), .JC_CS_RAM_B(jc_cs_b)
  );
  assign gpio_out = u_board.gpio_out;
  assign gpio_oe  = u_board.gpio_oe;
endmodule
