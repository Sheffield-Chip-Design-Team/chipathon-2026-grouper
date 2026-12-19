// Formal harness for ahb_spi_s_regs (hw/rtl/spi_s/ahb_spi_s_regs.sv).
//
// Protocol: hw/formal/ahb_lite_pc, manager rules assumed, responses proven.
// Function: safety properties that must hold for any bus traffic and any
// wiggling of the SPI pads, legal or not, with no host model. What a host gets
// for a given transaction is tested in hw/tb/spi_s/test_spi_s_regs.py.

`default_nettype none

module ahb_spi_s_regs_fv (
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
  input wire        ss, sck, mosi
);

  wire [31:0] HRDATA;
  wire        HREADYOUT, HRESP, miso, miso_oe, attn, irq;

  ahb_spi_s_regs dut (
    .HCLK, .HRESETn,
    .HADDR(HADDR[11:0]), .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADYOUT, .HRESP, .HREADYIN, .HSEL,
    .spi_s_ss_i(ss), .spi_s_sck_i(sck), .spi_s_mosi_i(mosi),
    .spi_s_miso_o(miso), .spi_s_miso_oe(miso_oe), .spi_s_attn_o(attn), .irq
  );

  ahb_lite_pc #(
    .AHBLitePC_Master (1'b0), .ERRM_PropertyType (1), .RECM_PropertyType (2), .AUXM_PropertyType (2),
    .ERRS_PropertyType (0), .RECS_PropertyType (0), .AUXS_PropertyType (2), .MAX_WAIT_STATES (1)
  ) u_pc (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(HSEL),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA, .HREADY(HREADYIN), .HREADYOUT, .HRESP
  );

  // ---- The data phase, tracked independently ---------------------------------
  logic       m_dp, m_write;
  logic [2:0] m_reg;
  logic [3:0] m_lanes;
  logic       m_hi;          // offset 0x20 or above in the 4 KiB window
  always @(posedge HCLK)
    if (!HRESETn) m_dp <= 1'b0;
    else if (HREADYIN) begin
      m_dp    <= HSEL && HTRANS[1];
      m_write <= HWRITE;
      m_reg   <= HADDR[4:2];
      m_lanes <= (HSIZE == 0 ? 4'h1 : HSIZE == 1 ? 4'h3 : 4'hF) << HADDR[1:0];
      m_hi    <= HADDR[11:5] != 0;
    end
  wire m_err = m_dp && (m_hi || m_reg > 3'd4 || (m_write && m_reg == 3'd3));
  wire m_wr  = m_dp && m_write && !m_err;

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;
  always @(*) begin
    if (!init_done) assume (!HRESETn);
    // One subordinate on the bus: HREADY is its own HREADYOUT while it owns
    // the data phase.
    if (m_dp) assume (HREADYIN == HREADYOUT);
`ifdef CPU_SS_MANAGER
    assume (HTRANS == 2'b00 || HTRANS == 2'b10);
    assume (HBURST == 3'b000);
    assume (HMASTLOCK == 1'b0);
`endif
  end

  // ---- Software's enables, modelled from the bus alone ---------------------------
  logic       m_enable;
  logic [3:0] m_irq_en;
  always @(posedge HCLK)
    if (!HRESETn) begin m_enable <= 1'b0; m_irq_en <= '0; end
    else if (m_wr && m_lanes[0]) begin
      if (m_reg == 3'd0) m_enable <= HWDATA[0];
      if (m_reg == 3'd2) m_irq_en <= HWDATA[3:0];
    end

  // ---- OUTBOX and REPLY_READY, modelled from the bus and the wire ----------------
  // No reset on OUTBOX: a byte is compared only once the CPU has written it.
  logic [3:0][7:0] m_outbox;
  logic [3:0]      m_outbox_valid;
  logic            m_reply;
  wire             m_outbox_wr = m_wr && m_reg == 3'd4 && m_lanes[0];
  always @(posedge HCLK) begin
    if (m_wr && m_reg == 3'd4)
      for (int b = 0; b < 4; b++)
        if (m_lanes[b]) m_outbox[b] <= HWDATA[8*b +: 8];
    if (!HRESETn) m_outbox_valid <= '0;
    else if (m_wr && m_reg == 3'd4) m_outbox_valid <= m_outbox_valid | m_lanes;
  end

  // ---- The host's view of the wire, modelled independently ----------------------
  // Mode 0, MSB first: the host drives MOSI and samples MISO on a rising SCK, and
  // the slave moves MISO on a falling one. The model rebuilds the command, the
  // address and every byte from the pins alone, so bit order, edge choice and
  // the address step are checked against the RTL rather than restated by it.
  logic       w_sck_q;
  logic [2:0] w_cnt;
  logic [6:0] w_bits;
  logic       w_have_cmd, w_write;
  logic [3:0] w_addr;
  logic [3:0][7:0] w_inbox;
  logic [3:0] w_inbox_valid;
  logic       w_miso;        // what the slave should be driving
  logic       w_miso_valid;  // the bit came from an outbox byte
  logic       w_armed;       // enabled, and SS seen high since
  logic       w_claim;       // REPLY_READY as sent in STATUS, not replaced since
  logic       w_rr_bit;      // MISO is carrying STATUS bit 0
  logic       w_rr_sent;     // ... with this value
  logic       w_read_ob;     // a whole OUTBOX byte has been read

  wire       w_busy = w_armed && !ss;
  wire       w_rise = w_busy &&  sck && !w_sck_q;
  wire       w_fall = w_busy && !sck &&  w_sck_q;
  wire [7:0] w_byte = {w_bits, mosi};
  wire       w_rd_outbox = w_have_cmd && !w_write && (w_addr[3:2] == 2'b10);

  always @(posedge HCLK)
    if (!HRESETn) begin
      w_sck_q <= 1'b0;  w_cnt <= '0;  w_bits <= '0;  w_have_cmd <= 1'b0;
      w_write <= 1'b0;  w_addr <= '0; w_inbox_valid <= '0; w_miso_valid <= 1'b0;
      w_armed <= 1'b0;  w_claim <= 1'b0;  w_rr_bit <= 1'b0;  w_read_ob <= 1'b0;
      m_reply <= 1'b0;
    end else begin
      w_sck_q <= sck;
      w_armed <= m_enable && (w_armed || ss);
      // REPLY_READY: set by the CPU; consumed only by a transaction that was
      // told it was set and read a whole OUTBOX byte of that reply
      if (!w_busy && w_armed && w_read_ob && w_claim) m_reply <= 1'b0;
      if (m_outbox_wr) m_reply <= 1'b1;
      if (!w_busy) begin
        w_cnt <= '0;  w_have_cmd <= 1'b0;  w_miso_valid <= 1'b0;
        w_claim <= 1'b0;  w_rr_bit <= 1'b0;  w_read_ob <= 1'b0;
      end else begin
        if (w_fall) w_rr_bit <= !w_have_cmd && w_cnt == 3'd7;
        if (w_fall && !w_have_cmd && w_cnt == 3'd7) begin
          w_claim   <= m_reply;
          w_rr_sent <= m_reply;
        end
        if (m_outbox_wr) w_claim <= 1'b0;
        if (w_rise && w_cnt == 3'd7 && w_have_cmd && !w_write && w_addr[3:2] == 2'b10)
          w_read_ob <= 1'b1;
        if (w_rise) begin
          w_bits <= w_byte[6:0];
          w_cnt  <= w_cnt + 3'd1;
          if (w_cnt == 3'd7) begin
            w_have_cmd <= 1'b1;
            if (!w_have_cmd) begin
              w_write <= w_byte[7];
              w_addr  <= w_byte[3:0];
            end else begin
              if (w_write && w_addr[3:2] == 2'b01) begin
                w_inbox[w_addr[1:0]]       <= w_byte;
                w_inbox_valid[w_addr[1:0]] <= 1'b1;
              end
              if (w_addr != 4'hF) w_addr <= w_addr + 4'd1;
            end
          end
        end
        if (w_fall) begin
          w_miso       <= m_outbox[w_addr[1:0]][3'd7 - w_cnt];
          w_miso_valid <= w_rd_outbox && m_outbox_valid[w_addr[1:0]];
        end
      end
    end

  logic past = 1'b0;
  always @(posedge HCLK) past <= HRESETn;

  always @(posedge HCLK) if (init_done && HRESETn) begin
    // The RTL's wire state is the model's
    W_BUSY:  assert (dut.busy == w_busy && dut.armed == w_armed);
    W_CNT:   assert (dut.bit_cnt == w_cnt);
    W_CMD:   assert (dut.have_cmd == w_have_cmd);
    W_SHIFT: assert (dut.shift == w_bits);
    W_SCK:   assert (dut.sck_r == w_sck_q);
    if (w_have_cmd) W_ADDR: assert (dut.host_addr == w_addr && dut.host_write == w_write);
    // Every INBOX byte the host has written holds what was on MOSI
    for (int b = 0; b < 4; b++)
      if (w_inbox_valid[b]) assert (dut.inbox[b] == w_inbox[b]);
    // While an OUTBOX byte is read, MISO carries it MSB first
    if (w_miso_valid) OUTBOX_DATA: assert (miso == w_miso);
    for (int b = 0; b < 4; b++)
      if (m_outbox_valid[b]) assert (dut.outbox[b] == m_outbox[b]);
    // REPLY_READY follows the claim rule, and the host is told the truth
    REPLY:      assert (dut.reply_ready == m_reply);
    W_CLAIM:    assert (dut.reply_claim == w_claim);
    W_READ_OB:  assert (dut.read_outbox == w_read_ob);
    if (!w_have_cmd) W_NO_READ: assert (!w_read_ob);
    if (!w_have_cmd && !w_rr_bit) W_NO_CLAIM: assert (!w_claim);
    // Bit 0 of STATUS is on the wire from the fall after the 7th rise to the next fall
    if (w_rr_bit) W_RR_WHEN: assert ((!w_have_cmd && w_cnt == 3'd7 && !w_sck_q) ||
                                     ( w_have_cmd && w_cnt == 3'd0 &&  w_sck_q));
    if (w_rr_bit) STATUS_RR: assert (miso == w_rr_sent);
  end

`ifdef FV_COVER
  // Reachability: each event, through a real transaction on the wire
  always @(posedge HCLK) if (init_done && HRESETn) begin
    COV_HOST_WROTE:  cover (dut.event_r[0]);
    COV_HOST_READ:   cover (dut.event_r[1]);
    COV_DOORBELL:    cover (dut.event_r[2]);
    COV_OVERWRITTEN: cover (dut.event_r[3]);
    COV_IRQ:         cover (irq);
    COV_MISO_OUTBOX: cover (w_miso_valid && w_rise && w_cnt == 3'd7);
    // The race: a reply posted during a host read of OUTBOX survives it
    COV_REPLY_KEPT:  cover (!w_busy && w_armed && w_read_ob && !w_claim && m_reply);
  end
`endif

  always @(posedge HCLK) if (init_done && HRESETn) begin
    // Induction invariants
    INV_WR:    assert (dut.write_r == (m_dp && m_write && !dut.err_second));
    INV_RD:    assert (dut.read_r  == (m_dp && !m_write && !dut.err_second));
    INV_ERR2:  assert (!dut.err_second || m_err);
    if (m_dp && !dut.err_second) begin
      INV_REG:   assert (dut.addr_r == m_reg);
      INV_LANES: assert (dut.lanes_r == m_lanes);
      INV_RES:   assert (dut.reserved_r == (m_hi || m_reg > 3'd4));
    end
    INV_PC:    assert (u_pc.dphase == m_dp);
    INV_EN:    assert (dut.ctrl_enable == m_enable && dut.irq_en == m_irq_en);

    // Off until software enables it, and only through the enabled events
    IRQ_OFF:      assert (m_irq_en != '0 || !irq);
    IRQ_IS_EVENT: assert (irq == |(dut.event_r & m_irq_en));
    // ATTN is REPLY_READY, the bit the CPU and the host read
    ATTN:         assert (attn == dut.reply_ready);
    // Never drives a bus on which it is not selected
    MISO_OE:      assert (!miso_oe || !ss);
    // Errors exactly where documented
    BUS_ERROR:    assert (HRESP == m_err);
    ZERO_WAIT:    assert (m_err || HREADYOUT);

    if (past) begin
      // A high SS always returns the wire side to idle
      if ($past(ss)) SS_IDLE: assert (dut.bit_cnt == 0 && !dut.have_cmd && !dut.wrote_inbox && !dut.read_outbox);
      if ($past(!m_enable)) DISABLED: assert (!dut.armed);
      // A pad in GPIO mode reads 0: nothing starts until SS has been seen high
      if (dut.armed && !$past(dut.armed)) WAIT_SS: assert ($past(ss && m_enable));
      // The outbox belongs to the CPU, the inbox to the host
      if (!$past(m_wr && m_reg == 3'd4)) OUTBOX_CPU_ONLY: assert (dut.outbox == $past(dut.outbox));
      if ($past(!dut.busy))              INBOX_HOST_ONLY: assert (dut.inbox == $past(dut.inbox));
      // Flags only fall when the CPU clears them, and never swallow an event
      for (int e = 0; e < 4; e++) begin
        if ($past(dut.event_r[e]) && !dut.event_r[e])
          assert ($past(m_wr && m_reg == 3'd1 && m_lanes[0] && HWDATA[e]) && !$past(dut.event_set[e]));
        if ($past(dut.event_set[e])) assert (dut.event_r[e]);
      end
      // While disabled nothing is recorded
      if ($past(!dut.armed)) assert ((dut.event_r & ~$past(dut.event_r)) == '0);
    end
  end

endmodule

`default_nettype wire
