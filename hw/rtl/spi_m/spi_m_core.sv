// SPI master core: clock divider + transmit path + receive path.

module spi_m_core #(
  parameter int CLK_DIV_BITS = 8,
  parameter int DATA_WIDTH = 8,
  parameter int FIFO_DEPTH = 4
) (
  input  logic                    clk,
  input  logic                    rst_n,

  // Control signals
  input  logic                    enable,
  input  logic [CLK_DIV_BITS-1:0] clk_div,

  input  logic                    start,
  input  logic                    cpol,
  input  logic                    cpha,

  input  logic [7:0]              opcode,
  input  logic                    cmd_en,

  input  logic                    addr_en,
  input  logic [1:0]              addr_bytes,
  input  logic [31:0]             addr,

  input  logic                    data_en,
  input  logic                    dir,
  input  logic [4:0]              dummy_cycles,
  input  logic [7:0]              data_len,

  output logic                    busy,
  output logic                    done,

  // FIFO interfaces
  input  logic                    flush_tx_fifo,
  input  logic [DATA_WIDTH-1:0]   tx_data,
  input  logic                    tx_write,
  output logic                    tx_full,
  output logic                    tx_empty,
  output logic                    tx_underrun,
  input  logic                    flush_rx_fifo,
  input  logic                    rx_read,
  output logic                    rx_full,
  output logic                    rx_empty,
  output logic                    rx_overrun,
  output logic [DATA_WIDTH-1:0]   rx_data,

  // SPI interface
  output logic                    spi_sck,
  output logic                    spi_mosi,
  input  logic                    spi_miso,
  output logic                    spi_cs_n
);

  logic spi_clk_en;
  logic data_phase;
  logic sck_sample;
  logic sck_launch;
  logic sck_active;
  logic sck_restart;
  logic received;

  logic [CLK_DIV_BITS-1:0] div_ctr;

  // ------------------------------------------------------------------------------
  // Programmable Clock Divider
  // ------------------------------------------------------------------------------
  // Pulses once per SCK half period: SCK = clk / (2 * (clk_div + 1)).
  // Held at clk_div while SCK is not running, so the first pulse of a
  // transfer comes clk_div + 1 cycles (a half period) after it starts:
  // CS_N setup to the first SCK edge is a half period at every divider.

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      div_ctr <= '0;
    else if (!sck_active || sck_restart || spi_clk_en)
      div_ctr <= clk_div;
    else
      div_ctr <= div_ctr - 1'b1;
  end

  assign spi_clk_en = sck_active && (div_ctr == '0);

  // ------------------------------------------------------------------------------
  // Transmit Path
  // ------------------------------------------------------------------------------

  spi_m_tx #(
    .DATA_WIDTH (DATA_WIDTH),
    .FIFO_DEPTH (FIFO_DEPTH)
  ) u_spi_m_tx (
    .clk            (clk),
    .rst_n          (rst_n),
    .spi_clk_en     (spi_clk_en),

    .enable         (enable),
    .start          (start),

    .cpol           (cpol),
    .cpha           (cpha),

    .opcode         (opcode),
    .cmd_en         (cmd_en),

    .addr_en        (addr_en),
    .addr_bytes     (addr_bytes),
    .addr           (addr),

    .data_en        (data_en),
    .dir            (dir),
    .dummy_cycles   (dummy_cycles),
    .data_len       (data_len),

    .busy           (busy),
    .done           (done),

    .data_phase     (data_phase),
    .sck_sample     (sck_sample),
    .sck_launch     (sck_launch),
    .sck_active     (sck_active),
    .sck_restart    (sck_restart),

    .flush_tx_fifo  (flush_tx_fifo),
    .tx_data        (tx_data),
    .tx_write       (tx_write),
    .tx_full        (tx_full),
    .tx_empty       (tx_empty),
    .tx_underrun    (tx_underrun),

    .spi_mosi       (spi_mosi),
    .spi_sck        (spi_sck),
    .spi_cs_n       (spi_cs_n)
  );

  // ------------------------------------------------------------------------------
  // Receive Path
  // ------------------------------------------------------------------------------
  // Only captures during the read data phase, on each SCK trailing edge

  spi_m_rx #(
    .DATA_WIDTH (DATA_WIDTH),
    .FIFO_DEPTH (FIFO_DEPTH)
  ) u_spi_m_rx (
    .clk            (clk),
    .rst_n          (rst_n),

    .rx_active      (data_phase && dir),
    .sck_sample     (sck_sample),

    .received       (),
    .rx_overrun     (rx_overrun),

    .flush_rx_fifo  (flush_rx_fifo),
    .rx_read        (rx_read),
    .rx_full        (rx_full),
    .rx_empty       (rx_empty),
    .rx_data        (rx_data),
    .spi_miso       (spi_miso)
  );

endmodule
