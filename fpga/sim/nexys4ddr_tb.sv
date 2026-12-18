// Simulation top: the board wrapper with a QSPI Pmod plugged into JA. The rest
// of the board is driven by fpga/sim/test_nexys4ddr.py through these ports.
`timescale 1ns/1ps
module nexys4ddr_tb (
  input  wire        CLK100MHZ, CPU_RESETN,
  input  wire [15:0] SW,
  input  wire        BTNU, BTNL, BTNR, BTND,
  output wire [15:0] LED,
  output wire        LED16_R,
  input  wire        UART_TXD_IN,
  output wire        UART_RXD_OUT,
  input  wire        ACL_MISO,
  output wire        ACL_MOSI, ACL_SCLK, ACL_CSN,
  output wire        M_CLK,
  input  wire        M_DATA
);
  wire cs_rom, cs_ram, cs_ram_b, sck;
  wire [3:0] sio;
  grouper_nexys4ddr_top u_board (
    .*,
    .LED16_G(), .LED16_B(), .LED17_R(), .LED17_G(), .LED17_B(),
    .CA(), .CB(), .CC(), .CD(), .CE(), .CF(), .CG(), .DP(), .AN(), .M_LRSEL(),
    .JA_CS_ROM(cs_rom), .JA_SIO(sio), .JA_SCK(sck), .JA_CS_RAM_A(cs_ram), .JA_CS_RAM_B(cs_ram_b)
  );
  qspi_pmod u_pmod (.cs_rom, .cs_ram, .sck, .sio);
endmodule
