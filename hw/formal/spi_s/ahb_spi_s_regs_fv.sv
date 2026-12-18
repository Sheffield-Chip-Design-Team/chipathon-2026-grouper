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
    .HADDR(HADDR[4:0]), .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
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
  always @(posedge HCLK)
    if (!HRESETn) m_dp <= 1'b0;
    else if (HREADYIN) begin
      m_dp    <= HSEL && HTRANS[1];
      m_write <= HWRITE;
      m_reg   <= HADDR[4:2];
      m_lanes <= (HSIZE == 0 ? 4'h1 : HSIZE == 1 ? 4'h3 : 4'hF) << HADDR[1:0];
    end
  wire m_err = m_dp && (m_reg > 3'd4 || (m_write && m_reg == 3'd3));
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

  logic past = 1'b0;
  always @(posedge HCLK) past <= HRESETn;

  always @(posedge HCLK) if (init_done && HRESETn) begin
    // Induction invariants
    INV_WR:    assert (dut.write_r == (m_dp && m_write && !dut.err_second));
    INV_RD:    assert (dut.read_r  == (m_dp && !m_write && !dut.err_second));
    INV_ERR2:  assert (!dut.err_second || m_err);
    if (m_dp && !dut.err_second) begin
      INV_REG:   assert (dut.addr_r == m_reg);
      INV_LANES: assert (dut.lanes_r == m_lanes);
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
