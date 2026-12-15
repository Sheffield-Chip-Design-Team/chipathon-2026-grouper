// FPGA-only helper: start a RAM image that was preloaded into the bitstream.
//
// The boot ROM is the silicon bootloader. It prints "hi\n" and then waits for
// commands; 'B' swaps the banks and boots from RAM. With `enable` set (SW15),
// this block watches the SoC's UART output, and the first time it sees "hi"
// after reset it sends a single 'B' (8N1) into the SoC's UART input. It sends
// nothing otherwise, so a PC on the USB-UART can still drive the bootloader.
//
// soc_tx is a flop output of the SoC, in this clock domain.

`default_nettype none

module uart_autoboot #(
  parameter int CLKS_PER_BIT = 432
) (
  input  wire clk,
  input  wire rst_n,
  input  wire enable,
  input  wire soc_tx,
  output reg  tx        // idles high
);

  localparam int CW = $clog2(CLKS_PER_BIT * 10 + 1);

  // ------------------------------------------------ receive the SoC's bytes
  logic          rx_busy, rx_valid;
  logic [3:0]    rx_bit;
  logic [CW-1:0] rx_cnt;
  logic [7:0]    rx_sh, rx_byte, prev_byte;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_busy <= 1'b0; rx_valid <= 1'b0; rx_bit <= '0; rx_cnt <= '0;
      rx_sh <= '0; rx_byte <= '0;
    end else begin
      rx_valid <= 1'b0;
      if (!rx_busy) begin
        if (!soc_tx) begin                       // start bit
          rx_busy <= 1'b1;
          rx_bit  <= '0;
          rx_cnt  <= CW'(CLKS_PER_BIT + CLKS_PER_BIT / 2 - 1);   // middle of bit 0
        end
      end else if (rx_cnt != 0) begin
        rx_cnt <= rx_cnt - 1'b1;
      end else if (rx_bit == 4'd8) begin         // stop bit
        rx_busy  <= 1'b0;
        rx_valid <= soc_tx;
        rx_byte  <= rx_sh;
      end else begin
        rx_sh  <= {soc_tx, rx_sh[7:1]};          // LSB first
        rx_bit <= rx_bit + 1'b1;
        rx_cnt <= CW'(CLKS_PER_BIT - 1);
      end
    end
  end

  // ------------------------------------------------ send 'B' once, after "hi"
  localparam logic [9:0] FRAME = {1'b1, 8'h42, 1'b0};   // stop, 'B', start

  logic          done, tx_busy;
  logic [3:0]    tx_bit;
  logic [CW-1:0] tx_cnt;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prev_byte <= '0; done <= 1'b0; tx_busy <= 1'b0; tx_bit <= '0; tx_cnt <= '0;
      tx <= 1'b1;
    end else begin
      if (rx_valid) prev_byte <= rx_byte;
      if (!done && enable && rx_valid && prev_byte == "h" && rx_byte == "i") begin
        done    <= 1'b1;
        tx_busy <= 1'b1;
        tx_bit  <= '0;
        tx_cnt  <= CW'(CLKS_PER_BIT - 1);
        tx      <= FRAME[0];
      end else if (tx_busy) begin
        if (tx_cnt != 0) begin
          tx_cnt <= tx_cnt - 1'b1;
        end else if (tx_bit == 4'd9) begin
          tx_busy <= 1'b0;
          tx      <= 1'b1;
        end else begin
          tx_bit <= tx_bit + 1'b1;
          tx     <= FRAME[tx_bit + 1'b1];
          tx_cnt <= CW'(CLKS_PER_BIT - 1);
        end
      end
    end
  end

endmodule

`default_nettype wire
