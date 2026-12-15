// SPI-attached 8-digit 7-segment display: stands in for an external display
// driver chip (a MAX7219, say) on the board the SoC drives.
//
// SPI mode 0 or 3, MSB first, sampled on SCK rising. Frames are counted in
// bits while CS# is low and take effect when CS# rises:
//
//   32 bits  hex mode: 8 nibbles, the first is the leftmost digit (AN7)
//   64 bits  raw mode: 8 bytes, the first is the leftmost digit; each byte is
//            {dp, g, f, e, d, c, b, a}, 1 = segment lit
//
// Any other length is ignored. Out of reset the display shows "--------".
//
// sck/mosi/cs_n come from SoC pad outputs, i.e. flops in this clock domain
// (the SoC's gated clock is a BUFGCE copy of clk), so one register stage is
// enough for edge detection.

`default_nettype none

module spi_7seg (
  input  wire       clk,
  input  wire       rst_n,
  input  wire       cs_n,
  input  wire       sck,
  input  wire       mosi,
  output reg  [7:0] seg_n,    // {dp, g, f, e, d, c, b, a}, active low
  output reg  [7:0] an_n      // digit enables, active low; [7] is leftmost
);

  localparam logic [7:0] DASH = 8'b0100_0000;

  function automatic logic [7:0] hex7(input logic [3:0] h);
    case (h)                 //  gfedcba
      4'h0: hex7 = 8'b0011_1111;
      4'h1: hex7 = 8'b0000_0110;
      4'h2: hex7 = 8'b0101_1011;
      4'h3: hex7 = 8'b0100_1111;
      4'h4: hex7 = 8'b0110_0110;
      4'h5: hex7 = 8'b0110_1101;
      4'h6: hex7 = 8'b0111_1101;
      4'h7: hex7 = 8'b0000_0111;
      4'h8: hex7 = 8'b0111_1111;
      4'h9: hex7 = 8'b0110_1111;
      4'ha: hex7 = 8'b0111_0111;
      4'hb: hex7 = 8'b0111_1100;
      4'hc: hex7 = 8'b0011_1001;
      4'hd: hex7 = 8'b0101_1110;
      4'he: hex7 = 8'b0111_1001;
      default: hex7 = 8'b0111_0001;
    endcase
  endfunction

  logic        sck_d, cs_n_d;
  logic [63:0] shreg;
  logic [6:0]  nbits;
  logic [7:0]  digit [0:7];   // [7] = leftmost

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sck_d  <= 1'b0;
      cs_n_d <= 1'b1;
      shreg  <= '0;
      nbits  <= '0;
      for (int i = 0; i < 8; i++) digit[i] <= DASH;
    end else begin
      sck_d  <= sck;
      cs_n_d <= cs_n;
      if (cs_n) begin
        nbits <= '0;
      end else if (sck && !sck_d && nbits != 7'd127) begin
        shreg <= {shreg[62:0], mosi};
        nbits <= nbits + 7'd1;
      end
      if (cs_n && !cs_n_d) begin
        if (nbits == 7'd32)
          for (int i = 0; i < 8; i++) digit[i] <= hex7(shreg[i*4 +: 4]);
        else if (nbits == 7'd64)
          for (int i = 0; i < 8; i++) digit[i] <= shreg[i*8 +: 8];
      end
    end
  end

  // Multiplex: each digit lit for 2^14 clocks (~3 kHz step, ~380 Hz refresh).
  logic [16:0] scan;
  wire  [2:0]  sel = scan[16:14];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      scan  <= '0;
      seg_n <= 8'hff;
      an_n  <= 8'hff;
    end else begin
      scan  <= scan + 17'd1;
      seg_n <= ~digit[sel];
      an_n  <= ~(8'b1 << sel);
    end
  end

endmodule

`default_nettype wire
