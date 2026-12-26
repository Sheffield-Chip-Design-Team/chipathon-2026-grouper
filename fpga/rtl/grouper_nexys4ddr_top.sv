// GrouperSoC on the Digilent Nexys 4 DDR / Nexys A7-100T.
//
// Everything in this file stands in for the board the chip would sit on. The
// SoC itself (grouper_soc_top) is the taped-out RTL, built with FPGA,
// FPGA_BSCAN_DTM and ROM_INIT_CONST (fpga/grouper_nexys4ddr.core).
//
//   100 MHz oscillator -> MMCM -> 40 MHz SoC clock
//   CPU_RESETN (red button) and MMCM lock -> async_rst_n
//   USB-UART           -> uart_rx / uart_tx (115200 baud with fpga/boot's ROM)
//   USB-JTAG           -> RISC-V debug via BSCANE2 (inside cpu_ss)
//
// GPIO pads. A pad's value is the SoC's output when OE is set, else what the
// board drives onto it; the core only sees a pad while its GPIO_IE bit is set,
// as the real pad's input buffer does. LD0-15 show pads 0-15.
//
//   pad 0-3    SW0-3 in
//   pad 4      SPI master SS   -> accelerometer CSN (qualified, see below)
//   pad 5,6,7  SPI master SCK, MOSI, MISO: one bus shared by the ADXL362,
//              the 7-segment display device and the PDM microphone
//   pad 8-14   SW13 down: the QSPI, to a Tiny Tapeout QSPI Pmod in header JA
//              (8 SCK, 9 CE0 -> PSRAM A, 10 CE1 -> flash, 11-14 SIO0-3)
//              SW13 up: the board's own parts, as follows
//   pad 8      display chip select, active low (a GPIO; idles high)
//   pad 9-14   LED16 R,G,B and LED17 R,G,B
//   pad 15     (SW13 up) microphone select: SCK clocks the mic, MISO <- M_DATA
//   pad 16-19  BTNU, BTNL, BTNR, BTND
//
// The accelerometer is selected only while SS is low, the display CS is high
// and the mic is not selected, so display and mic traffic (which also drive
// SS low) never reach it - the job a chip-select decoder does on a real board.
//
// FPGA_JTAG_PMOD (core target trace32) turns this into a stand-in for the die on
// the bench: 10 MHz, the ROM image that is in the layout, and the SoC's own
// jtag_* pins on header JB for a debug probe such as a CombiProbe, instead of
// debug through the FPGA's TAP. The display and microphone are off, so that pads
// 8-15 are free and read 0 (fixture A of docs/guide/bring-up-plan.md).
//
// SW15 up: once the boot ROM has printed "hi", send it 'B' so a RAM image
// preloaded into the bitstream (fpga/sw/preload.py) starts by itself.
// SW14 drives the microphone's L/R select (which clock edge it drives data on).

`default_nettype none

module grouper_nexys4ddr_top (
  input  wire        CLK100MHZ,
  input  wire        CPU_RESETN,

  input  wire [15:0] SW,
  input  wire        BTNU,
  input  wire        BTNL,
  input  wire        BTNR,
  input  wire        BTND,
  output wire [15:0] LED,
  output wire        LED16_R, LED16_G, LED16_B,
  output wire        LED17_R, LED17_G, LED17_B,

  output wire        CA, CB, CC, CD, CE, CF, CG, DP,
  output wire [7:0]  AN,

  input  wire        UART_TXD_IN,    // from the PC
  output wire        UART_RXD_OUT,   // to the PC

  input  wire        ACL_MISO,
  output wire        ACL_MOSI,
  output wire        ACL_SCLK,
  output wire        ACL_CSN,

  output wire        M_CLK,
  input  wire        M_DATA,
  output wire        M_LRSEL,

  // Pmod JA: Tiny Tapeout QSPI Pmod (W25Q128 flash, two APS6404L PSRAMs)
  output wire        JA_CS_ROM,      // JA1
  inout  wire [3:0]  JA_SIO,         // JA2, JA3, JA7, JA8
  output wire        JA_SCK,         // JA4
  output wire        JA_CS_RAM_A,    // JA9
  output wire        JA_CS_RAM_B     // JA10, never selected

`ifdef FPGA_JTAG_PMOD
  ,
  // Pmod JB: the chip's JTAG pads and reset (constr/nexys4ddr_trace32_pins.xdc).
  // The pulls are the ones the chip's pads have; JB_RST_N is for an open-drain driver.
  input  wire        JB_TMS,         // JB1,  pull-up
  input  wire        JB_TDI,         // JB2,  pull-up
  output wire        JB_TDO,         // JB3
  input  wire        JB_RST_N,       // JB4,  pull-up
  input  wire        JB_TCK,         // JB10, pull-down

  // Pmod JC: a second place for the QSPI Pmod, on the SPI master (SW10 up).
  // Same connector order as JA. SD2 and SD3 are never driven, only pulled up.
  output wire        JC_CS_ROM,      // JC1,  never selected
  inout  wire [3:0]  JC_SIO,         // JC2 MOSI, JC3 MISO, JC7, JC8
  output wire        JC_SCK,         // JC4
  output wire        JC_CS_RAM_A,    // JC9,  pad 4
  output wire        JC_CS_RAM_B     // JC10, never selected
`endif
);

  localparam int NUM_GPIO     = 20;
`ifdef FPGA_JTAG_PMOD
  localparam int  CLKS_PER_BIT = 520;    // 10 MHz / 19231 baud, as on the chip
  localparam real CLK_DIVIDE   = 100.0;  // 10 MHz
  wire jtag_tck = JB_TCK, jtag_tms = JB_TMS, jtag_tdi = JB_TDI, jtag_tdo, probe_rst_n = JB_RST_N;
  assign JB_TDO = jtag_tdo;
`else
  localparam int  CLKS_PER_BIT = 344;    // 40 MHz / 116279 baud: (clk_div 42 + 1) * 8
  localparam real CLK_DIVIDE   = 25.0;   // 40 MHz
  wire jtag_tck = 1'b0, jtag_tms = 1'b1, jtag_tdi = 1'b1, jtag_tdo, probe_rst_n = 1'b1;
`endif

  // ---------------------------------------------------------------- clock
  wire clk_mmcm, clk_fb, clk_fb_buf, locked, clk;

  MMCME2_BASE #(
    .CLKIN1_PERIOD    (10.0),
    .CLKFBOUT_MULT_F  (10.0),    // VCO 1000 MHz
    .CLKOUT0_DIVIDE_F (CLK_DIVIDE),
    .DIVCLK_DIVIDE    (1)
  ) u_mmcm (
    .CLKIN1   (CLK100MHZ),
    .CLKFBIN  (clk_fb_buf),
    .CLKFBOUT (clk_fb),
    .CLKOUT0  (clk_mmcm),
    .LOCKED   (locked),
    .RST      (1'b0),
    .PWRDWN   (1'b0),
    .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
    .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
  );
  BUFG u_bufg_fb  (.I (clk_fb),   .O (clk_fb_buf));
  BUFG u_bufg_clk (.I (clk_mmcm), .O (clk));

  // ---------------------------------------------------------------- reset
  // Asynchronous assert, synchronous release. grouper_soc_top's own
  // reset_controller then sequences the SoC.
  (* ASYNC_REG = "TRUE" *) logic [1:0] rst_sync;
  wire rst_req_n = CPU_RESETN & locked & probe_rst_n;
  always_ff @(posedge clk or negedge rst_req_n)
    if (!rst_req_n) rst_sync <= 2'b00;
    else            rst_sync <= {rst_sync[0], 1'b1};
  wire rst_n = rst_sync[1];

  // ---------------------------------------------------------------- SoC
  wire [NUM_GPIO-1:0] gpio_in, gpio_out, gpio_oe, gpio_ie;
  wire                soc_uart_tx, soc_uart_rx, inject_tx;

  grouper_soc_top #(
    .NUM_GPIO (NUM_GPIO)
  ) u_soc (
    .clk         (clk),
    .async_rst_n (rst_n),
    .jtag_tck    (jtag_tck),
    .jtag_tms    (jtag_tms),
    .jtag_tdi    (jtag_tdi),
    .jtag_tdo    (jtag_tdo),
    .uart_tx     (soc_uart_tx),
    .uart_rx     (soc_uart_rx),
    .gpio_in     (gpio_in),
    .gpio_out    (gpio_out),
    .gpio_oe     (gpio_oe),
    .gpio_cs     (),
    .gpio_sl     (),
    .gpio_ie     (gpio_ie),
    .gpio_pu     (),
    .gpio_pd     ()
  );

  // ---------------------------------------------------------------- pads
  wire disp_cs_n, mic_sel, acl_sel;
  wire [NUM_GPIO-1:0] board_in, pad;

  assign pad      = (gpio_oe & gpio_out) | (~gpio_oe & board_in);
  assign gpio_in  = pad & gpio_ie;

  wire pmod = ~SW[13];             // static: set it before releasing reset

  // SW12 up wires the SPI master (pads 4-7) to the SPI slave (pads 0-3) and the
  // slave's ATTN (pad 15) to pad 16, for sw/tests/test_spi_s_loop.c and
  // test_irq_sources.c. Undriven lines read 1, as with the bench's pull-ups.
  // The sensors on the master's pads are then off.
  wire spi_loop = SW[12];          // static

  // SW11 up, with SW13 up and SW12 down, brings the SPI slave out on JA for an
  // external host (sw/bringup/spi_host.py): JA2 SS, JA3 SCK, JA7 MOSI, JA8 MISO,
  // JA4 ATTN. No QSPI Pmod in JA then.
  wire spi_ext = SW[11] & ~pmod & ~spi_loop;   // static

  // SW10 up, with SW12 down, moves the SPI master (pads 4-7) from the accelerometer
  // to the QSPI Pmod's PSRAM A in header JC: fixture C, for test_spi_m.c.
`ifdef FPGA_JTAG_PMOD
  wire spi_mem  = SW[10] & ~spi_loop;   // static
  wire spi_miso = JC_SIO[1];
  assign JC_CS_ROM   = 1'b1;
  assign JC_CS_RAM_A = ~(spi_mem & gpio_oe[4] & ~gpio_out[4]);   // high until firmware drives pad 4 low
  assign JC_CS_RAM_B = 1'b1;
  assign JC_SCK      = spi_mem & gpio_oe[5] & gpio_out[5];
  assign JC_SIO      = {3'bzzz, (spi_mem && gpio_oe[6]) ? gpio_out[6] : 1'bz};
`else
  wire spi_mem  = 1'b0;
  wire spi_miso = 1'b0;
`endif

`ifdef FPGA_JTAG_PMOD
  localparam bit BOARD_PARTS = 1'b0;    // display and microphone
`else
  localparam bit BOARD_PARTS = 1'b1;
`endif
  assign disp_cs_n = pmod | ~BOARD_PARTS | pad[8];
  assign mic_sel   = ~pmod & BOARD_PARTS & ~spi_loop & pad[15];
  assign acl_sel   = ~pad[4] & disp_cs_n & ~mic_sel & ~spi_loop & ~spi_mem;

  assign board_in[2:0]   = spi_loop ? {pad[6], pad[5], pad[4]}               // MOSI, SCK, SS
                         : spi_ext  ? JA_SIO[2:0] : SW[2:0];
  assign board_in[3]     = spi_loop | SW[3];
  assign board_in[6:4]   = {3{spi_loop}};
  assign board_in[7]     = spi_loop ? pad[3] : spi_mem ? spi_miso : mic_sel ? M_DATA : (acl_sel ? ACL_MISO : 1'b0);
  assign board_in[8]     = BOARD_PARTS;       // display CS pulled up
  assign board_in[10:9]  = 2'b0;
  assign board_in[14:11] = pmod ? JA_SIO : 4'b0;
  assign board_in[15]    = spi_loop;
  assign board_in[16]    = spi_loop ? pad[15] : BTNU;
  assign board_in[17]    = BTNL;
  assign board_in[18]    = BTNR;
  assign board_in[19]    = BTND;

  assign LED = pad[15:0];
  assign {LED16_B, LED16_G, LED16_R} = pmod ? 3'b0 : pad[11:9];
  assign {LED17_B, LED17_G, LED17_R} = pmod ? 3'b0 : pad[14:12];

  // QSPI Pmod. A chip select is high unless the SoC drives its pad low, so the
  // memories stay deselected from configuration until firmware sets up the pads.
  assign JA_SCK      = spi_ext ? gpio_oe[15] & gpio_out[15] : pmod & gpio_oe[8] & gpio_out[8];
  assign JA_CS_RAM_A = ~(pmod & gpio_oe[9]  & ~gpio_out[9]);
  assign JA_CS_ROM   = ~(pmod & gpio_oe[10] & ~gpio_out[10]);
  assign JA_CS_RAM_B = 1'b1;
  for (genvar i = 0; i < 3; i++) begin : gen_sio
    assign JA_SIO[i] = (pmod && gpio_oe[11 + i]) ? gpio_out[11 + i] : 1'bz;
  end
  assign JA_SIO[3] = (pmod && gpio_oe[14])   ? gpio_out[14]
                   : (spi_ext && gpio_oe[3]) ? gpio_out[3] : 1'bz;

  // Accelerometer
  assign ACL_CSN  = ~acl_sel;
  assign ACL_SCLK = pad[5];
  assign ACL_MOSI = pad[6];

  // Microphone: clocked only while selected, so it sleeps otherwise.
  assign M_CLK   = mic_sel & pad[5];
  assign M_LRSEL = SW[14];

  // 7-segment display device on the SPI bus
  wire [7:0] seg_n;
  spi_7seg u_disp (
    .clk   (clk),
    .rst_n (rst_n),
    .cs_n  (disp_cs_n),
    .sck   (pad[5]),
    .mosi  (pad[6]),
    .seg_n (seg_n),
    .an_n  (AN)
  );
  assign {DP, CG, CF, CE, CD, CC, CB, CA} = seg_n;

  // ---------------------------------------------------------------- UART
  uart_autoboot #(
    .CLKS_PER_BIT (CLKS_PER_BIT)
  ) u_autoboot (
    .clk     (clk),
    .rst_n   (rst_n),
    .enable  (SW[15]),
    .soc_tx  (soc_uart_tx),
    .tx      (inject_tx)
  );

  assign soc_uart_rx  = UART_TXD_IN & inject_tx;   // both idle high
  assign UART_RXD_OUT = soc_uart_tx;

endmodule

`default_nettype wire
