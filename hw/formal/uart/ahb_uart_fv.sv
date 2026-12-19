// Formal harness for ahb_uart (hw/rtl/uart/ahb_uart.sv) with the whole UART
// core below it (FIFOs, clock divider, TX/RX shift registers, synchroniser).
//
//   1. AHB-Lite protocol: hw/formal/ahb_lite_pc as a subordinate-side checker.
//      Manager rules assumed, subordinate rules (ERRS/RECS) proven.
//   2. Function, against a model written from the register map in ahb_uart.sv:
//      - CTRL reads back what was written, per byte lane; reset values
//        (enable/tx/rx/break 0, resync 1, divider all ones);
//      - writes to STATUS and RXDATA, writes to a full TX FIFO and reads of an
//        empty RX FIFO get a two-cycle ERROR; nothing else does;
//      - an OKAY read of CTRL returns the model's value.
//
// uart_rx and every bus input are free. Reset is asserted in the first cycle
// and may reassert later. `CPU_SS_MANAGER restricts the manager to what
// cpu_ss issues (single IDLE/NONSEQ transfers).

`default_nettype none

module ahb_uart_fv (
  input wire        HCLK,
  input wire        HRESETn,
  input wire        HSEL,
  input wire [31:0] HADDR,
  input wire [1:0]  HTRANS,
  input wire        HWRITE,
  input wire [2:0]  HSIZE,
  input wire [2:0]  HBURST,
  input wire [3:0]  HPROT,
  input wire        HMASTLOCK,
  input wire [31:0] HWDATA,
  input wire        HREADYIN,
  input wire        uart_rx
);

  wire [31:0] HRDATA;
  wire HREADYOUT, HRESP;
  wire rx_irq, rx_error_irq, rx_pending, error_pending, tx_empty_pending, uart_tx;

  ahb_uart dut (
    .HCLK, .HRESETn, .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS,
    .HWDATA, .HWRITE, .HRDATA, .HREADYOUT, .HRESP, .HREADYIN, .HSEL,
    .rx_irq, .rx_error_irq, .rx_pending, .error_pending, .tx_empty_pending,
    .uart_tx, .uart_rx
  );

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;

  always @(*) begin
    if (!init_done) assume (!HRESETn);
    // Byte, halfword, word only (generate_byte_select_32 leaves others X).
    assume (HSIZE <= 3'd2);
`ifdef CPU_SS_MANAGER
    assume (HTRANS == 2'b00 || HTRANS == 2'b10);
    assume (HBURST == 3'b000);
    assume (HMASTLOCK == 1'b0);
`endif
  end

  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b0),
    .ERRM_PropertyType (1),
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),
    .RECS_PropertyType (0),
    .AUXS_PropertyType (2),
    .MAX_WAIT_STATES   (1)
  ) u_pc (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(HSEL),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY(HREADYIN), .HREADYOUT, .HRESP
  );

  // ---- Model ---------------------------------------------------------------

  localparam logic [1:0] A_CTRL = 2'd0, A_STATUS = 2'd1, A_TX = 2'd2, A_RX = 2'd3;

  function automatic logic [3:0] lanes(input logic [1:0] a, input logic [2:0] s);
    case (s)
      3'd0:    return 4'b0001 << a;
      3'd1:    return 4'b0011 << {a[1], 1'b0};
      default: return 4'b1111;
    endcase
  endfunction

  logic       m_dp, m_dp_write;
  logic [1:0] m_dp_reg;
  logic [3:0] m_dp_lanes;
  logic       m_dp_rx_empty;   // RX FIFO empty in the address phase of a read
  logic [6:0] m_ctrl_lo;       // {break, resync, rx_en, tx_en, enable} + 2 self-clearing
  logic [9:0] m_div;

  always @(posedge HCLK) begin
    if (!HRESETn) begin
      m_dp      <= 1'b0;
      m_ctrl_lo <= 7'b000_1000;
      m_div     <= '1;
    end else begin
      if (m_dp && m_dp_write && m_dp_reg == A_CTRL) begin
        if (m_dp_lanes[0]) m_ctrl_lo <= HWDATA[6:0];
        if (m_dp_lanes[2]) m_div[7:0] <= HWDATA[23:16];
        if (m_dp_lanes[3]) m_div[9:8] <= HWDATA[25:24];
      end
      if (HREADYOUT) begin
        m_dp          <= HSEL && HREADYIN && HTRANS[1];
        m_dp_write    <= HWRITE;
        m_dp_reg      <= HADDR[3:2];
        m_dp_lanes    <= lanes(HADDR[1:0], HSIZE);
        m_dp_rx_empty <= dut.status_rx_empty;
      end
    end
  end

  // An error is due when this data phase is one of the refused accesses.
  wire m_err = m_dp && (m_dp_write ? (m_dp_reg == A_STATUS || m_dp_reg == A_RX ||
                                      (m_dp_reg == A_TX && dut.status_tx_full))
                                   : (m_dp_reg == A_RX && m_dp_rx_empty));

  logic err_second = 1'b0;     // second cycle of an ERROR response
  always @(posedge HCLK) err_second <= HRESETn && m_dp && m_err && !HREADYOUT;

  always @(*) if (init_done && HRESETn) begin
    if (m_dp && !err_second) begin
      UART_ERR_FIRST:  assert (HRESP == m_err && HREADYOUT == !m_err);
    end
    if (m_dp && !m_dp_write && m_dp_reg == A_CTRL && HREADYOUT) begin
      UART_CTRL_READ:  assert (HRDATA == {6'b0, m_div, 11'b0, m_ctrl_lo[4:0]});
    end
    if (!m_dp && !err_second) begin
      UART_IDLE_OKAY:  assert (HREADYOUT && !HRESP);
    end
    UART_CTRL_STATE: assert ({dut.ctrl_tx_break, dut.ctrl_rx_resync_en, dut.ctrl_rx_en,
                              dut.ctrl_tx_en, dut.ctrl_enable} == m_ctrl_lo[4:0]
                             && dut.ctrl_clk_div == m_div);
  end

  always @(posedge HCLK) if (HRESETn) begin
    C_TX_ERR:   cover (m_dp && m_dp_write && m_dp_reg == A_TX && m_err);
    C_RX_READ:  cover (m_dp && !m_dp_write && m_dp_reg == A_RX && !m_err);
    C_CTRL_RD:  cover (m_dp && !m_dp_write && m_dp_reg == A_CTRL && HRDATA[0]);
  end

endmodule
