// Formal harness for ahb_spi_m (hw/rtl/spi_m/ahb_spi_m.sv)
//
// Two layers:
//   1. AHB-Lite protocol - hw/formal/ahb_lite_pc as a subordinate-side
//      checker: manager rules (ERRM) assumed, subordinate rules (ERRS/RECS)
//      proven. ERRM_HWDATA_WAIT holds write data through wait states and
//      ERRM_HREADY_ROUTE returns HREADYOUT as the bus HREADY.
//   2. CTRL function - an independent model of the CTRL register at 0x00
//      (docs/blocks/spi_m/spec.md, GRPR-SPIM-016/-022/-026), checked against
//      the DUT every cycle, plus the response timing of a CTRL write:
//        - a write covering lane 0 (CPHA, CPOL, ENABLE) takes exactly one wait
//          state, then OKAY if CPOL == CPHA, else the two-cycle ERROR;
//        - a CTRL write that does not cover lane 0 takes none;
//        - an OKAY write lands on the lanes it covers unless the block is
//          BUSY; an ERROR write changes nothing;
//        - a CTRL read returns the model.
//   3. SPI wire timing in modes 0 and 3: MOSI changes only on a falling SCK
//      edge while selected; SCK runs only while selected and otherwise sits
//      at CPOL; CS_N rises only after SCK has been still for two cycles.
//      Back-to-back transfers are whatever the free manager issues, so a
//      write pipelined behind a CTRL write, or behind its ERROR, is covered.
//
// Every top-level input is free (MISO included), subject to the assumptions.
// Reset is asserted in the first cycle and may reassert at any later rising
// edge. The SPI engine clocks part of its logic through clk_gate, so this runs
// in multiclock mode with HCLK from ../soc/fv_clk.v (one cycle = two steps),
// and every input changes only just after a rising edge, as in periph_ss_fv.
// `CPU_SS_MANAGER restricts the manager to what cpu_ss issues (IDLE/NONSEQ,
// SINGLE, unlocked).

`default_nettype none

module ahb_spi_m_fv (
  input wire        HRESETn,
  input wire        HSEL,
  input wire [4:0]  HADDR,
  input wire [1:0]  HTRANS,
  input wire        HWRITE,
  input wire [2:0]  HSIZE,
  input wire [2:0]  HBURST,
  input wire [3:0]  HPROT,
  input wire        HMASTLOCK,
  input wire [31:0] HWDATA,
  input wire        HREADYIN,
  input wire        spi_m_miso_i
);

  wire HCLK;
  fv_clk u_clk (.clk(HCLK));

  // ---- DUT -----------------------------------------------------------------

  wire [31:0] HRDATA;
  wire        HREADYOUT, HRESP;
  wire        spi_m_mosi_o, spi_m_sck_o, spi_m_cs_n_o, irq;

  ahb_spi_m dut (
    .HCLK, .HRESETn,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADYOUT, .HRESP,
    .HREADYIN, .HSEL,
    .spi_m_mosi_o, .spi_m_sck_o, .spi_m_cs_n_o, .spi_m_miso_i,
    .irq
  );

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;

  // Inputs only change just after a rising edge (periph_ss_fv.sv does the same).
  logic [4:0] HADDR_q; logic [1:0] HTRANS_q; logic [2:0] HSIZE_q, HBURST_q; logic [3:0] HPROT_q;
  logic [31:0] HWDATA_q; logic HSEL_q, HWRITE_q, HMASTLOCK_q, HREADYIN_q, HRESETn_q, miso_q;
  always @(negedge HCLK) begin
    HADDR_q <= HADDR; HTRANS_q <= HTRANS; HSIZE_q <= HSIZE; HBURST_q <= HBURST; HPROT_q <= HPROT;
    HWDATA_q <= HWDATA; HSEL_q <= HSEL; HWRITE_q <= HWRITE; HMASTLOCK_q <= HMASTLOCK;
    HREADYIN_q <= HREADYIN; HRESETn_q <= HRESETn; miso_q <= spi_m_miso_i;
  end
  always @(*) if (!HCLK && init_done)
    assume (HADDR == HADDR_q && HTRANS == HTRANS_q && HSIZE == HSIZE_q && HBURST == HBURST_q &&
            HPROT == HPROT_q && HWDATA == HWDATA_q && HSEL == HSEL_q && HWRITE == HWRITE_q &&
            HMASTLOCK == HMASTLOCK_q && HREADYIN == HREADYIN_q && HRESETn == HRESETn_q &&
            spi_m_miso_i == miso_q);

  always @(*) begin
    if (!init_done) assume (!HRESETn);
`ifdef CPU_SS_MANAGER
    assume (HTRANS == 2'b00 || HTRANS == 2'b10);
    assume (HBURST == 3'b000);
    assume (HMASTLOCK == 1'b0);
`endif
  end

  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b0),
    .ERRM_PropertyType (1),   // assume
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),   // check
    .RECS_PropertyType (0),   // check
    .AUXS_PropertyType (2),
    .MAX_WAIT_STATES   (4)    // DATA store: 3 lanes; CTRL lane 0: 1; ERROR: 1
  ) u_pc (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(HSEL),
    .HADDR({27'b0, HADDR}), .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY(HREADYIN), .HREADYOUT, .HRESP
  );

  // ---- Data-phase tracking ---------------------------------------------------

  function automatic logic [3:0] lanes(input logic [1:0] a, input logic [2:0] s);
    case (s)
      3'd0:    lanes = 4'b0001 << a;
      3'd1:    lanes = a[1] ? 4'b1100 : 4'b0011;
      default: lanes = 4'b1111;
    endcase
  endfunction

  logic       dp;          // a transfer to this block is in its data phase
  logic       dp_write;
  logic [2:0] dp_word;
  logic [3:0] dp_lanes;
  logic [2:0] dp_cyc;      // cycles already spent in this data phase
  logic       err1_seen;   // the first ERROR cycle has been seen

  always @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      dp <= 1'b0; dp_write <= 1'b0; dp_word <= '0; dp_lanes <= '0;
      dp_cyc <= '0; err1_seen <= 1'b0;
    end else if (HREADYIN) begin
      dp        <= HSEL && HTRANS[1];
      dp_write  <= HWRITE;
      dp_word   <= HADDR[4:2];
      dp_lanes  <= lanes(HADDR[1:0], HSIZE);
      dp_cyc    <= '0;
      err1_seen <= 1'b0;
    end else begin
      if (dp_cyc != 3'd7) dp_cyc <= dp_cyc + 3'd1;
      if (HRESP) err1_seen <= 1'b1;
    end
  end

  // Write data holds through wait states (IHI 0033C 3.3). ahb_lite_pc's
  // ERRM_HWDATA_WAIT does not hold it in multiclock mode (the counterexample
  // changed HWDATA right after the edge that began the wait), so state it here:
  // the value settled in the first cycle of a data phase lasts to its end,
  // on the lanes the transfer covers.
  logic [31:0] wdata_dp;
  always @(negedge HCLK) if (dp && dp_cyc == 3'd0) wdata_dp <= HWDATA;
  // Only the transfer's own byte lanes must hold; the others stay free, so a
  // DUT that read an unselected lane would still be caught.
  wire [31:0] dp_mask = {{8{dp_lanes[3]}}, {8{dp_lanes[2]}}, {8{dp_lanes[1]}}, {8{dp_lanes[0]}}};
  always @(*) if (init_done && HRESETn && dp && dp_cyc != 3'd0) assume (((HWDATA ^ wdata_dp) & dp_mask) == '0);
  // While this block owns the data phase the bus HREADY is its HREADYOUT
  // (ERRM_HREADY_ROUTE, stated here too so induction does not rely on the
  // checker's own data-phase registers).
  always @(*) if (init_done && HRESETn && dp) assume (HREADYIN == HREADYOUT);

  wire ctrl_wr  = dp && dp_write && dp_word == 3'd0;
  wire ctrl_rd  = dp && !dp_write && dp_word == 3'd0;
  wire bad_pair = HWDATA[0] != HWDATA[1];

  // ---- CTRL model -------------------------------------------------------------

  logic       m_cpha, m_cpol, m_en, m_ie_done, m_ie_err;
  logic [7:0] m_div;

  always @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      m_cpha <= 1'b0; m_cpol <= 1'b0; m_en <= 1'b0;
      m_div  <= 8'd1; m_ie_done <= 1'b0; m_ie_err <= 1'b0;
    end else if (ctrl_wr && HREADYIN && !HRESP && !dut.xfer_busy) begin
      // the transfer completes with OKAY and the block is not BUSY
      if (dp_lanes[0]) begin m_cpha <= HWDATA[0]; m_cpol <= HWDATA[1]; m_en <= HWDATA[3]; end
      if (dp_lanes[1]) m_div <= HWDATA[15:8];
      if (dp_lanes[2]) begin m_ie_done <= HWDATA[16]; m_ie_err <= HWDATA[17]; end
    end
  end

  wire [31:0] m_ctrl = {14'b0, m_ie_err, m_ie_done, m_div, 4'b0, m_en, 1'b0, m_cpol, m_cpha};

  // ---- Properties ---------------------------------------------------------------

  always @(*) begin
    if (init_done && HRESETn) begin
      // The DUT's CTRL fields always equal the model.
      SPIM_CTRL_MODEL: assert ({dut.ctrl_ie_err, dut.ctrl_ie_done, dut.ctrl_clk_div,
                                dut.ctrl_enable, dut.ctrl_cpol, dut.ctrl_cpha} ==
                               {m_ie_err, m_ie_done, m_div, m_en, m_cpol, m_cpha});

      // Lane-0 CTRL write: one plain wait state, then OKAY for an equal pair or
      // the first ERROR cycle for an unequal one (GRPR-SPIM-016).
      if (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd0)
        SPIM_CTRL_L0_WAIT: assert (!HREADYOUT && !HRESP);
      if (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd1)
        SPIM_CTRL_L0_RESP: assert (bad_pair ? (!HREADYOUT && HRESP) : (HREADYOUT && !HRESP));
      if (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd2)
        SPIM_CTRL_L0_ERR2: assert (bad_pair && HREADYOUT && HRESP);
      if (ctrl_wr && dp_lanes[0])
        SPIM_CTRL_L0_BOUND: assert (dp_cyc <= 3'd2);

      // Tracking invariants: the harness's data phase and the DUT's pipeline
      // register agree (these also carry the induction).
      if (ctrl_wr && dp_cyc == 3'd0)
        SPIM_INV_PIPE: assert (dut.write_enable && dut.word_address_r == 3'd0 &&
                               dut.byte_select_r == dp_lanes);
      if (dut.write_enable && dut.word_address_r == 3'd0)
        SPIM_INV_PIPE_BACK: assert (ctrl_wr && dut.byte_select_r == dp_lanes);
      if (dut.cfg_wait_r)
        SPIM_INV_WAIT: assert (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd1 &&
                               dut.cfg_bad_r == (wdata_dp[0] != wdata_dp[1]));
      if (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd0)
        SPIM_INV_NOWAIT: assert (!dut.cfg_wait_r && !dut.err_second_cycle);
      // No transfer to this block waits more than 3 cycles (a word store to
      // DATA: one per remaining lane), so every data phase ends.
      if (dp)
        SPIM_INV_BOUND: assert (dp_cyc <= 3'd3);
      if (dut.err_second_cycle)
        SPIM_INV_ERR2: assert (dp && HRESP);

      // A CTRL write without lane 0: zero-wait OKAY.
      if (ctrl_wr && !dp_lanes[0])
        SPIM_CTRL_NO_L0_ZERO_WAIT: assert (HREADYOUT && !HRESP);

      // A CTRL read: zero-wait OKAY with the model's value.
      if (ctrl_rd)
        SPIM_CTRL_READ: assert (HREADYOUT && !HRESP && HRDATA == m_ctrl);

      // Response timing comes from flops: HREADYOUT/HRESP never depend on
      // HWDATA in the cycle it is first presented (the old combinational path).
      if (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd0)
        SPIM_CTRL_NO_WDATA_PATH: assert (dut.cfg_stall && !dut.err_req);
    end
  end

  // ---- SPI wire timing (modes 0 and 3, the only legal pairs) ----------------
  // Both modes sample MOSI on the rising SCK edge, so a slave sees half a
  // period of setup and hold exactly when MOSI changes only on falling edges
  // while selected (SPIM-ISSUE-034/036). CS_N may not fall or rise on an SCK
  // edge, and rises only after SCK has been idle for a half period or more
  // (SPIM-ISSUE-025/035). Each pin's previous values are kept per HCLK cycle;
  // wire_hist counts cycles since reset was last asserted.

  logic       sck_q, sck_q2, mosi_q, csn_q, cpol_q;
  logic [1:0] wire_hist;
  always @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) wire_hist <= 2'd0;
    else if (wire_hist != 2'd3) wire_hist <= wire_hist + 2'd1;
  end
  // Rising SCK edges in the current CS_N-low window (for the covers).
  logic [3:0] rises_q;
  always @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) rises_q <= 4'd0;
    else if (spi_m_cs_n_o) rises_q <= 4'd0;
    else if (spi_m_sck_o && !sck_q && rises_q != 4'd15) rises_q <= rises_q + 4'd1;
  end
  logic        desc_hold_q, cpol_d_q;
  logic [26:0] desc_q, desc_now;
  assign desc_now = {dut.cmd_len, dut.cmd_dummy, dut.cmd_dir, dut.cmd_data_en, dut.cmd_addr_bytes,
                     dut.cmd_addr_en, dut.cmd_en, dut.cmd_opcode};
  logic [7:0]  div_q;
  always @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) desc_hold_q <= 1'b0;
    else          desc_hold_q <= dut.xfer_busy;
  end
  always @(posedge HCLK) begin
    desc_q <= desc_now; cpol_d_q <= dut.ctrl_cpol; div_q <= dut.ctrl_clk_div;
  end
  always @(posedge HCLK) begin
    sck_q  <= spi_m_sck_o;  sck_q2 <= sck_q;
    mosi_q <= spi_m_mosi_o; csn_q  <= spi_m_cs_n_o;
    cpol_q <= dut.ctrl_cpol;
  end

  always @(*) begin
    if (init_done && HRESETn) begin
      // Only equal pairs are ever accepted (carries the wire induction).
      SPIM_INV_MODE: assert (dut.ctrl_cpol == dut.ctrl_cpha);
      // The descriptor and mode the core runs on cannot change from START
      // until the core is idle again (SPIM-ISSUE-040).
      if (desc_hold_q)
        SPIM_DESC_STABLE: assert (desc_now == desc_q && dut.ctrl_cpol == cpol_d_q &&
                                  dut.ctrl_clk_div == div_q);
      // A pending late load only exists in a write data phase, with SCK idle.
      if (dut.u_spi_m_core.u_spi_m_tx.load_pending)
        SPIM_INV_LOAD_PENDING: assert (dut.u_spi_m_core.u_spi_m_tx.data_phase &&
                                       !dut.u_spi_m_core.u_spi_m_tx.dir &&
                                       spi_m_sck_o == dut.ctrl_cpol);
    end
    if (init_done && HRESETn && wire_hist >= 2'd2) begin
      // MOSI changes only while SCK is low after the change: on a falling
      // edge, or while SCK rests low (the late first-bit load of
      // SPIM-ISSUE-037). Never on a rising edge or while SCK is high, where
      // a mode 0/3 slave is sampling or holding.
      if (!spi_m_cs_n_o && !csn_q && spi_m_mosi_o != mosi_q)
        SPIM_WIRE_MOSI_SCK_LOW: assert (!spi_m_sck_o);
      // While deselected SCK only follows a CPOL write to the new idle level.
      if (spi_m_sck_o != sck_q)
        SPIM_WIRE_SCK_SELECTED: assert ((!spi_m_cs_n_o && !csn_q) ||
                                        (spi_m_cs_n_o && csn_q && spi_m_sck_o == cpol_q));
      if (spi_m_cs_n_o && csn_q)
        SPIM_WIRE_SCK_IDLE: assert (spi_m_sck_o == cpol_q);
      if (spi_m_cs_n_o && !csn_q && wire_hist == 2'd3)
        SPIM_WIRE_CS_HOLD: assert (spi_m_sck_o == sck_q && sck_q == sck_q2);
    end
  end

  // ---- Covers -----------------------------------------------------------------

  // Two lane-0 CTRL writes back to back, the second issued in the cycle the
  // first completes, both landing; and a transfer issued in an ERROR's second
  // cycle.
  logic ctrl_ok_done, ctrl_ok_done2, err_then_ap;
  always @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin ctrl_ok_done <= 1'b0; ctrl_ok_done2 <= 1'b0; err_then_ap <= 1'b0; end
    else begin
      if (ctrl_wr && dp_lanes[0] && HREADYIN && !HRESP && HSEL && HTRANS[1] && HWRITE &&
          HADDR[4:2] == 3'd0 && lanes(HADDR[1:0], HSIZE) == 4'b1111)
        ctrl_ok_done <= 1'b1;
      if (ctrl_ok_done && ctrl_wr && dp_lanes[0] && HREADYIN && !HRESP && !dut.xfer_busy)
        ctrl_ok_done2 <= 1'b1;
      if (ctrl_wr && HREADYIN && HRESP && HSEL && HTRANS[1])
        err_then_ap <= 1'b1;
    end
  end
  always @(*) begin
    if (init_done && HRESETn) begin
      SPIM_COVER_B2B_CTRL:     cover (ctrl_ok_done2);
      SPIM_COVER_ERR_THEN_AP:  cover (err_then_ap);
      SPIM_COVER_ILLEGAL_PAIR: cover (ctrl_wr && dp_lanes[0] && dp_cyc == 3'd2);
      // A write data phase that waited for its first byte (SPIM-ISSUE-037).
      SPIM_COVER_LATE_LOAD: cover (dut.u_spi_m_core.u_spi_m_tx.late_load);
      SPIM_COVER_BUSY_REFUSED: cover (ctrl_wr && HREADYIN && !HRESP && dut.xfer_busy);
      // A transfer runs to the end in each mode (CS_N rises after SCK ran).
      // A whole byte (8 rising SCK edges) ends with CS_N rising, in each mode.
      SPIM_COVER_BYTE_MODE0:   cover (spi_m_cs_n_o && !csn_q && !dut.ctrl_cpol && rises_q >= 4'd8);
      SPIM_COVER_BYTE_MODE3:   cover (spi_m_cs_n_o && !csn_q &&  dut.ctrl_cpol && rises_q >= 4'd8);
    end
  end

endmodule
