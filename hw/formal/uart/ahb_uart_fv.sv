// Formal harness for ahb_uart (hw/rtl/uart/ahb_uart.sv) with the whole UART
// core below it (FIFOs, clock divider, TX/RX shift registers, synchroniser).
//
//   1. AHB-Lite protocol: hw/formal/ahb_lite_pc as a subordinate-side checker.
//      Manager rules assumed, subordinate rules (ERRS/RECS) proven.
//   2. Function, against a model written from the register map in ahb_uart.sv:
//      - CTRL reads back what was written, per byte lane; reset values
//        (enable/tx/rx/break 0, resync 1, divider all ones);
//      - writes to STATUS and RXDATA, writes to a full TX FIFO and reads of an
//        empty RX FIFO (full/empty from the FIFO model) get a two-cycle
//        ERROR; nothing else does;
//      - an OKAY read of CTRL returns the model's value.
//   3. The FIFOs, against a four-entry queue per direction kept here from bus
//      transfers, uart_tx's fetch strobe and uart_rx's frame-done strobe: the
//      status flags, the byte loaded into the TX shift register, RXDATA reads
//      and the overrun flag. The AUX_* assertions are induction strengthening
//      (DUT pointers and storage against the model), not requirements.
//      KNOWN_TX_FLUSH_ZERO pins a real quirk: a TX flush between fetch and
//      shift load sends 0x00 (docs/system/known-issues.md).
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

  logic err_second = 1'b0;     // second cycle of an ERROR response: not a new data phase
  logic [2:0] n_tx, n_rx;   // FIFO model occupancy, 0..4 (see FIFO models below)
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
        m_dp_rx_empty <= (n_rx == 3'd0);
      end
    end
  end


  // ---- FIFO models -----------------------------------------------------------
  // One queue per direction, kept by the harness. Pushes and pops come from
  // outside the FIFO: TX pushes are accepted AHB writes to TXDATA, TX pops the
  // transmitter's fetch; RX pushes are completed bytes from the receiver, RX
  // pops AHB reads of RXDATA. Flush is decoded from the harness's own CTRL
  // model. Full/empty, error responses, overrun and data are checked against
  // these queues, not against the DUT's flags.

  localparam int D = 4;
  logic [7:0] q_tx [0:D-1];
  logic [7:0] q_rx [0:D-1];
  logic       m_flush_tx, m_flush_rx;  // the cycle after a CTRL write with bit 5/6
  logic [7:0] m_tx_popped;             // byte the transmitter fetched last
  logic       m_tx_popped_v;
  logic       m_tx_flush_after_pop;    // a TX flush came between the fetch and the shift-register load
  logic [7:0] m_rx_popped;             // byte the RXDATA read in data phase must return
  logic       m_rx_rd_dp;
  logic       m_rx_rd_flushed;         // that read met a flush: the FIFO returns 0

  wire ctrl_wr0  = m_dp && !err_second && m_dp_write && m_dp_reg == A_CTRL && m_dp_lanes[0];
  wire tx_push   = m_dp && !err_second && m_dp_write && m_dp_reg == A_TX && m_dp_lanes[0] && n_tx != 3'd4 && !m_flush_tx;
  wire tx_pop    = dut.u_uart.u_uart_tx.fifo_read && n_tx != 3'd0 && !m_flush_tx;
  wire rx_done   = dut.u_uart.u_uart_rx.fifo_write;            // receiver completed a byte
  wire rx_push   = rx_done && n_rx != 3'd4 && !m_flush_rx;
  wire rx_pop    = HSEL && HREADYIN && HTRANS[1] && !HWRITE && HADDR[3:2] == A_RX
                   && n_rx != 3'd0 && !m_flush_rx;

  always @(posedge HCLK) begin
    if (!HRESETn) begin
      n_tx <= 0; n_rx <= 0; m_flush_tx <= 0; m_flush_rx <= 0;
      m_tx_popped_v <= 0; m_rx_rd_dp <= 0; m_rx_popped <= 0; m_rx_rd_flushed <= 0; m_tx_flush_after_pop <= 0;
    end else begin
      m_flush_tx <= ctrl_wr0 && HWDATA[5];
      m_flush_rx <= ctrl_wr0 && HWDATA[6];
      // TX
      if (tx_pop) m_tx_flush_after_pop <= 1'b0; else if (m_flush_tx) m_tx_flush_after_pop <= 1'b1;
      if (m_flush_tx) n_tx <= 0;
      else begin
        if (tx_pop) begin
          m_tx_popped <= q_tx[0]; m_tx_popped_v <= 1'b1;
          for (int i = 0; i < D-1; i++) q_tx[i] <= q_tx[i+1];
        end
        if (tx_push) q_tx[tx_pop ? n_tx - 3'd1 : n_tx] <= HWDATA[7:0];
        n_tx <= n_tx + {2'b0, tx_push} - {2'b0, tx_pop};
      end
      // RX
      m_rx_rd_dp <= 1'b0;
      m_rx_rd_flushed <= HSEL && HREADYIN && HTRANS[1] && !HWRITE && HADDR[3:2] == A_RX
                         && n_rx != 3'd0 && m_flush_rx;
      if (m_flush_rx) n_rx <= 0;
      else begin
        if (rx_pop) begin
          m_rx_popped <= q_rx[0]; m_rx_rd_dp <= 1'b1;
          for (int i = 0; i < D-1; i++) q_rx[i] <= q_rx[i+1];
        end
        if (rx_push) q_rx[rx_pop ? n_rx - 3'd1 : n_rx] <= dut.u_uart.u_uart_rx.fifo_wdata;
        n_rx <= n_rx + {2'b0, rx_push} - {2'b0, rx_pop};
      end
    end
  end

  // Helper invariants tying the queues to the FIFO storage (for induction).
  wire [1:0] tx_rp = dut.u_uart.u_uart_tx.u_fifo.rptr, tx_wp = dut.u_uart.u_uart_tx.u_fifo.wptr;
  wire [1:0] rx_rp = dut.u_uart.u_uart_rx.u_fifo.rptr, rx_wp = dut.u_uart.u_uart_rx.u_fifo.wptr;
  always @(*) if (init_done && HRESETn) begin
    if (m_tx_popped_v) AUX_TX_RDATA: assert (dut.u_uart.u_uart_tx.u_fifo.rdata == (m_tx_flush_after_pop ? 8'h00 : m_tx_popped));
    if (dut.u_uart.u_uart_tx.state != 2'd0) AUX_TX_FETCHED: assert (m_tx_popped_v);
    AUX_N: assert (n_tx <= 3'd4 && n_rx <= 3'd4);
    AUX_FLUSH: assert (m_flush_tx == dut.ctrl_flush_tx_fifo && m_flush_rx == dut.ctrl_flush_rx_fifo);
    AUX_TX_FLAGS: assert (!(dut.u_uart.u_uart_tx.u_fifo.full && dut.u_uart.u_uart_tx.u_fifo.empty)
                          && ((dut.u_uart.u_uart_tx.u_fifo.full || dut.u_uart.u_uart_tx.u_fifo.empty) == (tx_wp == tx_rp)));
    AUX_RX_FLAGS: assert (!(dut.u_uart.u_uart_rx.u_fifo.full && dut.u_uart.u_uart_rx.u_fifo.empty)
                          && ((dut.u_uart.u_uart_rx.u_fifo.full || dut.u_uart.u_uart_rx.u_fifo.empty) == (rx_wp == rx_rp)));
    AUX_TX_PTR: assert (2'(tx_wp - tx_rp) == n_tx[1:0]);
    AUX_RX_PTR: assert (2'(rx_wp - rx_rp) == n_rx[1:0]);
    if (m_rx_rd_dp) AUX_RX_POP: assert (dut.u_uart.u_uart_rx.u_fifo.rdata == m_rx_popped);
    if (m_rx_rd_flushed) AUX_RX_FLUSHED: assert (dut.u_uart.u_uart_rx.u_fifo.rdata == 8'd0);
    AUX_RX_RD: assert ((m_rx_rd_dp || m_rx_rd_flushed) ==
                       (m_dp && !m_dp_write && m_dp_reg == A_RX && !m_dp_rx_empty));
  end

  for (genvar i = 0; i < D; i++) begin : g_aux_mem
    always @(*) if (init_done && HRESETn) begin
      if (i < n_tx) AUX_TX_MEM: assert (dut.u_uart.u_uart_tx.u_fifo.memory[2'(tx_rp + i)] == q_tx[i]);
      if (i < n_rx) AUX_RX_MEM: assert (dut.u_uart.u_uart_rx.u_fifo.memory[2'(rx_rp + i)] == q_rx[i]);
    end
  end

  always @(*) if (init_done && HRESETn) begin
    FIFO_TX_FULL:  assert (dut.status_tx_full  == (n_tx == 3'd4));
    FIFO_TX_EMPTY: assert (dut.status_tx_empty == (n_tx == 3'd0));
    FIFO_RX_FULL:  assert (dut.status_rx_full  == (n_rx == 3'd4));
    FIFO_RX_EMPTY: assert (dut.status_rx_empty == (n_rx == 3'd0));
    // A byte the receiver completes while the FIFO is full is reported and dropped.
    FIFO_RX_OVERRUN: assert (dut.rx_overrun == (rx_done && n_rx == 3'd4));
    // The transmitter shifts out the byte it fetched, in FIFO order.
    // The transmitter shifts out the byte it fetched, in FIFO order ...
    if (dut.u_uart.u_uart_tx.shift_load && !m_tx_flush_after_pop)
      FIFO_TX_DATA: assert (m_tx_popped_v && dut.u_uart.u_uart_tx.fifo_rdata == m_tx_popped);
    // ... unless a TX flush lands between the fetch and the load (one bit time):
    // the flush clears the FIFO's read register and the frame, whose start bit
    // is already on the line, carries 0x00. Known RTL behaviour (19 Dec 2026,
    // docs/system/known-issues.md); asserted so that any change to it shows.
    if (dut.u_uart.u_uart_tx.shift_load && m_tx_flush_after_pop)
      KNOWN_TX_FLUSH_ZERO: assert (dut.u_uart.u_uart_tx.fifo_rdata == 8'h00);
    // An OKAY RXDATA read returns the oldest byte.
    if (m_dp && !m_dp_write && m_dp_reg == A_RX && HREADYOUT && !HRESP)
      FIFO_RX_DATA: assert (HRDATA == {24'b0, m_rx_rd_flushed ? 8'd0 : m_rx_popped});
  end

  // An error is due when this data phase is one of the refused accesses.
  wire m_err = m_dp && (m_dp_write ? (m_dp_reg == A_STATUS || m_dp_reg == A_RX ||
                                      (m_dp_reg == A_TX && n_tx == 3'd4))
                                   : (m_dp_reg == A_RX && m_dp_rx_empty));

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
    C_TX_SHIFT: cover (dut.u_uart.u_uart_tx.shift_load && m_tx_popped == 8'hA5);
    // RX full and overrun need four or five received frames (~400 cycles at the
    // smallest divider), past the cover depth; the cocotb UART suites reach them.
    C_TX_FLUSH_ZERO: cover (dut.u_uart.u_uart_tx.shift_load && m_tx_flush_after_pop && m_tx_popped == 8'hA5
                            && dut.u_uart.u_uart_tx.fifo_rdata == 8'h00);
  end

endmodule
