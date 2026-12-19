// Arty A7-100T wrapper around grouper_soc_top (origin/dev).
//
// 100 MHz board clock -> 10 MHz SoC clock (the bootloader and SYS_CLK_HZ in
// sw/src/config.h assume 10 MHz; 19200 baud).
//
// Pad map (io_ss.sv):  0-3 LEDs/switches | 4-7 SPI master -> ChipKit SPI hdr
//                      (the header is SPI slave pads 0-3 when those are selected)
//                      8 QSPI SCK (STARTUPE2 -> flash CCLK) | 9 CE0 (unused)
//                      10 CE1 -> flash CS | 11-14 SIO0-3 -> flash DQ0-3
module arty_top #(
  parameter real CLK_DIVIDE = 80.0    // SoC clock = 800 MHz / CLK_DIVIDE
) (
  input  wire        CLK100MHZ,
  input  wire        btn0,            // reset (active high)
  input  wire [3:0]  sw,
  output wire [3:0]  led,
  output wire        uart_rxd_out,    // FPGA TX -> FTDI
  input  wire        uart_txd_in,     // FTDI -> FPGA RX
  output wire        qspi_cs,
  inout  wire [3:0]  qspi_dq,
  inout  wire        ck_ss,
  inout  wire        ck_sck,
  inout  wire        ck_mosi,
  inout  wire        ck_miso,
  output wire        ck_io30          // SPI slave ATTN -> Pi GPIO25
);
  localparam int NUM_GPIO = 20;

  // ---- clock: 100 MHz * 8 / 80 = 10 MHz -------------------------------
  wire clk_fb, clk_mmcm, locked, clk10;
  MMCME2_BASE #(
    .CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(8.0), .DIVCLK_DIVIDE(1),
    .CLKOUT0_DIVIDE_F(CLK_DIVIDE)
  ) u_mmcm (
    .CLKIN1(CLK100MHZ), .CLKFBIN(clk_fb), .CLKFBOUT(clk_fb),
    .CLKOUT0(clk_mmcm), .LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0),
    .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
    .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUTB()
  );
  BUFG u_bufg (.I(clk_mmcm), .O(clk10));

  wire rst_n = locked & ~btn0;

  // ---- SoC ------------------------------------------------------------
  wire [NUM_GPIO-1:0] gpio_in, gpio_out, gpio_oe;
  wire [NUM_GPIO-1:0] gpio_cs, gpio_sl, gpio_ie, gpio_pu, gpio_pd;

  grouper_soc_top #(.NUM_GPIO(NUM_GPIO)) u_soc (
    .clk(clk10), .async_rst_n(rst_n),
    .jtag_tck(1'b0), .jtag_tms(1'b0), .jtag_tdi(1'b0), .jtag_tdo(),
    .uart_tx(uart_rxd_out), .uart_rx(uart_txd_in),
    .gpio_in(gpio_in), .gpio_out(gpio_out), .gpio_oe(gpio_oe),
    .gpio_cs(gpio_cs), .gpio_sl(gpio_sl), .gpio_ie(gpio_ie),
    .gpio_pu(gpio_pu), .gpio_pd(gpio_pd)
  );

  // ---- pads -----------------------------------------------------------
  // pads 0-3: LEDs out, switches in
  assign led = gpio_out[3:0] & gpio_oe[3:0];

  // pads 4-7: SPI master on the ChipKit SPI header. Driven only when the pad's
  // output enable is set, otherwise high-Z (the Pi is wired here).
  assign ck_ss   = gpio_oe[4] ? gpio_out[4] : 1'bz;
  assign ck_sck  = gpio_oe[5] ? gpio_out[5] : 1'bz;
  assign ck_mosi = gpio_oe[6] ? gpio_out[6] : 1'bz;

  // The same header serves the SPI slave (pads 0-3), with the Pi as host.
  // Firmware selects it by enabling the slave's alternate functions: pad 15
  // (ATTN, on ck_io30) is then driven, and the master's pads must stay off.
  wire spi_s_mode = gpio_oe[15] & ~gpio_oe[4];
  assign ck_miso = (spi_s_mode && gpio_oe[3]) ? gpio_out[3] : 1'bz;

  assign ck_io30 = spi_s_mode ? gpio_out[15] : 1'bz;

  // pad 8: flash clock through STARTUPE2 (CCLK is a dedicated pin)
  wire flash_sck = gpio_out[8];
  STARTUPE2 #(.PROG_USR("FALSE"), .SIM_CCLK_FREQ(0.0)) u_startup (
    .CFGCLK(), .CFGMCLK(), .EOS(), .PREQ(),
    .CLK(1'b0), .GSR(1'b0), .GTS(1'b0), .KEYCLEARB(1'b1),
    .PACK(1'b0), .USRCCLKO(flash_sck), .USRCCLKTS(1'b0),
    .USRDONEO(1'b1), .USRDONETS(1'b1)
  );

  // pad 10: flash chip select (idle high via pull-up in the XDC)
  assign qspi_cs = gpio_out[10] | ~gpio_oe[10];

  // pads 11-14: flash DQ0-3
  genvar i;
  generate for (i = 0; i < 4; i++) begin : g_dq
    IOBUF u_io (.IO(qspi_dq[i]), .I(gpio_out[11+i]), .T(~gpio_oe[11+i]), .O(gpio_in[11+i]));
  end endgenerate

  // everything else reads 0 / switches
  assign gpio_in[2:0]   = spi_s_mode ? {ck_mosi, ck_sck, ck_ss} : sw[2:0];
  assign gpio_in[3]     = sw[3];
  assign gpio_in[4]     = 1'b0;
  assign gpio_in[5]     = 1'b0;
  assign gpio_in[6]     = 1'b0;
  assign gpio_in[7]     = ck_miso;
  assign gpio_in[8]     = flash_sck;
  assign gpio_in[10:9]  = 2'b11;
  assign gpio_in[19:15] = '0;
endmodule
