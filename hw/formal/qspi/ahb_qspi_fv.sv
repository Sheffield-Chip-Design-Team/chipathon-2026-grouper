// Formal harness for ahb_qspi (hw/rtl/qspi/ahb_qspi.sv + qspi.sv)
//
// There is no published property set for QSPI, so these are written from the
// RTL's own comments, the APS6404L and N25Q032A datasheets, and the findings
// of reports/qspi_review_16_12_2026.md (Fn below):
//
//   1. AHB-Lite: hw/formal/ahb_lite_pc on the port, selected by HSEL (the
//      registers) or HMEMSEL (the memory window). Manager rules assumed,
//      subordinate ERRS rules proven. Wait states are unbounded here (a
//      transfer at CLKDIV 255 is thousands of cycles); the live task bounds
//      them for a fixed configuration.
//   2. Serial bus:
//        QSPI_CE_ONEHOT        at most one chip select low
//        QSPI_OE_DESELECTED    no SIO driven while both selects are high
//        QSPI_OE_LEGAL         SIO enables are 0000, 1100/1101 (single-bit,
//                              WP#/HOLD# held) or 1111 (QPI)
//        QSPI_OE_MODE          ... and match the mode latched at START
//        QSPI_WP_HOLD_HIGH     single-bit: SIO2/SIO3 driven high while CE# is
//                              low (F9)
//        QSPI_NO_DRIVE_ON_READ no data line driven in the dummy or read-data
//                              phase (in mode 3, the last write group may be
//                              held until the falling edge that follows it)
//        QSPI_TX_STABLE_AT_SAMPLE driven SIO value and enable do not change on
//                              the rising SCK edge the device samples on (F3)
//        QSPI_SCK_QUIET        SCK holds still while deselected
//        QSPI_SCK_AT_CE_EDGE   SCK does not move in the cycle CE# moves
//        QSPI_SCK_IDLE_AT_CE   ... and sits at the latched polarity there
//                              (modes 0 and 3 both start and end at CPOL)
//        QSPI_MODE_0_OR_3      no transfer runs in SPI mode 1 or 2 (F10)
//   3. PSRAM tCEM policy (F4):
//        QSPI_PSRAM_POLICY     a PSRAM transfer runs at CLKDIV 0, and past
//                              the opcode it is QPI with at most
//                              PSRAM_MAX_DUMMY wait cycles
//        QSPI_TCEM (task tcem) CE#0 low for at most TCEM_CYCLES HCLK (8 us at
//                              10 MHz), for every configuration and access
//                              pattern
//   4. NOR protection (F5):
//        QSPI_NOR_PROTECTED    without FLASH_WRITE_EN, a NOR transfer only
//                              uses a read-only opcode (this harness's own
//                              copy of the N25Q032A list) and never writes
//                              data; the window never writes the NOR
//   5. Register path (F1, F2, F6, F7, F8):
//        QSPI_START_NOT_DROPPED  the engine is idle whenever it is started
//        QSPI_ONE_START          manual and window starts never coincide
//        QSPI_MANUAL_RUNS_CMD    a manual START runs the CMD descriptor
//        QSPI_MANUAL_DONE        a manual command's completion sets DONE
//        QSPI_REFUSED_KEEPS_CMD  a refused START leaves CMD unchanged
//        QSPI_START_NO_ERROR     a START write is never answered with ERROR
//        QSPI_CTRL_STABLE_BUSY   CTRL does not change while the engine runs
//        QSPI_INIT_CLEARED       a PSRAM 0x99 or 0xF5 clears INIT_DONE
//   6. Memory window:
//        QSPI_STREAM_SEQUENTIAL  a continued transaction serves the next
//                                address, same direction, as the word before it
//        QSPI_WINDOW_MEMCFG      a window transfer goes to MEMCFG.TARGET and a
//                                QPI window read waits MEMCFG.DUMMY cycles,
//                                whatever CMD holds
//   7. Liveness (task live): at CLKDIV 0 with at most 8 dummy cycles, no
//      access waits more than LIVE_MAX_WAIT cycles.
//
// The DUT is checked as one subordinate on a bus: HREADYIN equals our own
// HREADYOUT whenever the data phase on the bus is ours, and is free
// otherwise. HSEL and HMEMSEL are never both high (the interconnect proves
// that: XBAR_QMEM_EXCL in hw/formal/interconnect).

`default_nettype none

module ahb_qspi_fv (
  input wire        HCLK,
  input wire        HRESETn,
  input wire        HSEL,
  input wire        HMEMSEL,
  input wire [11:0] HADDR,
  input wire [22:0] HMEMADDR,
  input wire [1:0]  HTRANS,
  input wire        HWRITE,
  input wire [2:0]  HSIZE,
  input wire [2:0]  HBURST,
  input wire [3:0]  HPROT,
  input wire        HMASTLOCK,
  input wire [31:0] HWDATA,
  input wire        HREADYIN,
  input wire [3:0]  qspi_sio_i
);

  localparam int TCEM_CYCLES     = 80;
  localparam int PSRAM_MAX_DUMMY = 8;   // ahb_qspi's default
`ifndef LIVE_MAX_WAIT
  `define LIVE_MAX_WAIT 400
`endif
  localparam int LIVE_MAX_WAIT = `LIVE_MAX_WAIT;

  // qspi.sv state_t / ahb_qspi.sv mem_state_t encodings
  localparam logic [2:0] ST_IDLE = 3'd0, ST_COMMAND = 3'd1, ST_ADDRESS = 3'd2,
                         ST_DUMMY = 3'd3, ST_DATA = 3'd4, ST_STREAM_WAIT = 3'd5;

  // N25Q032A commands that cannot program, erase or change the device,
  // written out independently of the RTL's nor_read_only_opcode().
  function automatic logic nor_safe(input logic [7:0] op);
    nor_safe = op == 8'h03 || op == 8'h0B || op == 8'h3B || op == 8'hBB || op == 8'h6B || op == 8'hEB ||
               op == 8'h9E || op == 8'h9F || op == 8'hAF || op == 8'h5A ||
               op == 8'h05 || op == 8'h70 || op == 8'h85 || op == 8'h65 || op == 8'hB5 ||
               op == 8'h4B || op == 8'hE8 || op == 8'h04 || op == 8'h66 || op == 8'h99;
  endfunction

  // ---- DUT -----------------------------------------------------------------

  wire [31:0] HRDATA;
  wire        HREADYOUT, HRESP, irq;
  wire        qspi_sck_o;
  wire [1:0]  qspi_ce_n_o;
  wire [3:0]  qspi_sio_o, qspi_sio_oe;

  ahb_qspi dut (
    .HCLK, .HRESETn,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADYOUT, .HRESP,
    .HREADYIN, .HSEL,
    .HMEMSEL, .HMEMADDR,
    .qspi_sck_o, .qspi_ce_n_o, .qspi_sio_i, .qspi_sio_o, .qspi_sio_oe,
    .irq
  );

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;

  // Is the data phase now on the bus ours?
  logic dp_ours;
  always @(posedge HCLK)
    if (!HRESETn)      dp_ours <= 1'b0;
    else if (HREADYIN) dp_ours <= (HSEL || HMEMSEL) && HTRANS[1];

  always @(*) begin
    if (!init_done) assume (!HRESETn);
    assume (!(HSEL && HMEMSEL));
    if (dp_ours) assume (HREADYIN == HREADYOUT);
`ifndef ANY_MANAGER
    // What Hazard3 issues (ip/hazard3/hdl/hazard3_cpu_1port.v): single
    // IDLE/NONSEQ transfers, no locks.
    assume (HTRANS == 2'b00 || HTRANS == 2'b10);
    assume (HBURST == 3'b000);
    assume (HMASTLOCK == 1'b0);
`endif
`ifdef LIVE
    // One fixed, fast configuration: the bound below depends on both.
    assume (dut.ctrl_clkdiv == 8'd0);
    assume (dut.cmd_dummy <= 8'd8);
    assume (dut.memcfg_dummy <= 8'd8);
`endif
  end

  ahb_lite_pc #(
    .ADDR_WIDTH        (12),
    .AHBLitePC_Master  (1'b0),
    .ERRM_PropertyType (1),   // assume
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),   // check
`ifdef LIVE
    .RECS_PropertyType (0),   // check the wait bound
`else
    .RECS_PropertyType (2),
`endif
    .AUXS_PropertyType (2),
    .MAX_WAIT_STATES   (LIVE_MAX_WAIT)
  ) u_pc (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(HSEL || HMEMSEL),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY(HREADYIN), .HREADYOUT, .HRESP
  );

  // ---- Observation -----------------------------------------------------------

  wire [2:0] q_state = dut.u_qspi.state;
  wire       q_quad  = dut.u_qspi.quad_mode_latched;
  wire       q_cpol  = dut.u_qspi.cpol_latched;
  wire       q_dir   = dut.u_qspi.dir_latched;
  wire       ce_low  = qspi_ce_n_o != 2'b11;

  // Window address phases the DUT accepted, newest two.
  logic        w_valid, w_prev_valid;
  logic [22:0] w_addr,  w_prev_addr;
  logic [2:0]  w_size,  w_prev_size;
  logic        w_write, w_prev_write;
  always @(posedge HCLK)
    if (!HRESETn) begin
      w_valid <= 1'b0; w_prev_valid <= 1'b0;
    end else if (dut.mem_request) begin
      w_prev_valid <= w_valid;  w_valid <= 1'b1;
      w_prev_addr  <= w_addr;   w_addr  <= HMEMADDR;
      w_prev_size  <= w_size;   w_size  <= HSIZE;
      w_prev_write <= w_write;  w_write <= HWRITE;
    end

  wire [22:0] w_prev_bytes = (w_prev_size == 3'd0) ? 23'd1 : (w_prev_size == 3'd1) ? 23'd2 : 23'd4;
  wire        continuing   = (q_state == ST_STREAM_WAIT) && dut.core_stream_next && !dut.core_stream_stop;

  // Was the transfer in the engine started by the CMD register?
  logic h_manual;
  always @(posedge HCLK)
    if (!HRESETn) h_manual <= 1'b0;
    else if (q_state == ST_IDLE && dut.core_start) h_manual <= dut.manual_core_start;

  // Consecutive HCLK cycles with a chip select low.
  logic [7:0] ce_run;
  always @(posedge HCLK)
    if (!HRESETn || !ce_low) ce_run <= 8'd0;
    else if (ce_run != 8'hff) ce_run <= ce_run + 8'd1;

  // A START write in its data phase, and whether the engine took it.
  wire start_wr   = dut.start_requested;
  wire start_took = dut.manual_core_start;

  // Previous START write (for one-cycle-later checks).
  logic p_start_wr;
  always @(posedge HCLK)
    if (!HRESETn) p_start_wr <= 1'b0;
    else          p_start_wr <= start_wr;

  // ---- Properties ------------------------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin
    QSPI_CE_ONEHOT:        assert (qspi_ce_n_o != 2'b00);
    QSPI_OE_DESELECTED:    assert (ce_low || qspi_sio_oe == 4'b0000);
    QSPI_OE_LEGAL:         assert (qspi_sio_oe == 4'b0000 || qspi_sio_oe == 4'b1100 ||
                                   qspi_sio_oe == 4'b1101 || qspi_sio_oe == 4'b1111);
    QSPI_OE_MODE:          assert ((qspi_sio_oe != 4'b1111 || q_quad) &&
                                   (!(qspi_sio_oe == 4'b1100 || qspi_sio_oe == 4'b1101) || !q_quad));
    // F9: WP# and HOLD# held high while a single-bit transfer selects a device.
    QSPI_WP_HOLD_HIGH:     assert (!(ce_low && !q_quad) || (qspi_sio_oe[3:2] == 2'b11 && qspi_sio_o[3:2] == 2'b11));
    // In mode 3 the last address bit is held for half a period after its
    // sampling edge, so the drive ends at the first leading edge of the
    // dummy / read phase (SCK still at CPOL until then).
    QSPI_NO_DRIVE_ON_READ: assert (!(q_state == ST_DUMMY || (q_state == ST_DATA && q_dir)) ||
                                   (q_quad ? qspi_sio_oe == 4'b0000 : qspi_sio_oe[1:0] == 2'b00) ||
                                   (dut.u_qspi.cpha_latched && qspi_sck_o == q_cpol));
    QSPI_MODE_0_OR_3:      assert (q_state == ST_IDLE || dut.u_qspi.cpha_latched == q_cpol);

    // F4: tCEM policy.
    QSPI_PSRAM_POLICY:     assert (!(qspi_ce_n_o == 2'b10) ||
                                   (dut.u_qspi.clkdiv_latched == 8'd0 &&
                                    (q_state == ST_COMMAND || q_state > ST_STREAM_WAIT || q_quad) &&
                                    (!dut.u_qspi.data_en_latched || dut.u_qspi.dummy_latched <= 8'(PSRAM_MAX_DUMMY))));

    // F5: no NOR program, erase or register write without FLASH_WRITE_EN.
    QSPI_NOR_PROTECTED:    assert (!(dut.core_start && dut.core_target) ||
                                   (dut.mapped_core_start ? dut.core_dir :
                                    (dut.ctrl_flash_write_en ||
                                     (nor_safe(dut.core_opcode) && !(dut.core_data_en && !dut.core_dir)))));

    if ($past(init_done) && $past(HRESETn)) begin
      // Idle SCK follows CTRL.CPOL, so it may move once on returning to idle
      // if CPOL was rewritten while the engine was idle. Otherwise no edge
      // while deselected.
      QSPI_SCK_QUIET:      assert (!(!ce_low && !$past(ce_low) && $stable(dut.ctrl_cpol) &&
                                     $stable(q_state == ST_IDLE)) || $stable(qspi_sck_o));
      QSPI_SCK_AT_CE_EDGE: assert ($stable(qspi_ce_n_o) || $stable(qspi_sck_o));
      QSPI_SCK_IDLE_AT_CE: assert ($stable(qspi_ce_n_o) || q_state == ST_IDLE || qspi_sck_o == q_cpol);
    end

    QSPI_STREAM_SEQUENTIAL: assert (!continuing ||
      (w_valid && w_prev_valid && w_addr == w_prev_addr + w_prev_bytes && w_write == w_prev_write));

    // The window's target and read wait cycles come from MEMCFG, not CMD.
    QSPI_WINDOW_MEMCFG:     assert (!dut.mapped_core_start ||
                                    (dut.core_target == dut.memcfg_target &&
                                     (dut.mem_write || !dut.ctrl_quad_mode || dut.core_dummy == dut.memcfg_dummy)));

    // F1/F2 (owner bit). Every start pulse reaches an idle engine, a manual
    // START launches the CMD descriptor (not a pending window access), and a
    // manual transfer always sets STATUS.DONE when it ends, whatever the
    // window is doing.
    QSPI_START_NOT_DROPPED: assert (!dut.core_start || !dut.core_busy);
    QSPI_ONE_START:         assert (!(dut.manual_core_start && dut.mapped_core_start));
    QSPI_MANUAL_RUNS_CMD:   assert (!dut.manual_core_start ||
                                    (dut.core_opcode == dut.cmd_opcode && !dut.core_stream_enable));
    // A PSRAM reset or Exit Quad Mode, once launched, has undone the QPI
    // initialisation.
    QSPI_INIT_CLEARED:      assert (!(dut.manual_core_start && !dut.core_target &&
                                      (dut.core_opcode == 8'h99 || dut.core_opcode == 8'hF5)) || !dut.status_init_done);
    // F7: refused or not, a START write is answered OKAY.
    QSPI_START_NO_ERROR:    assert (!start_wr || !HRESP);
    if ($past(init_done) && $past(HRESETn)) begin
      QSPI_MANUAL_DONE:     assert (!($past(dut.core_done) && $past(h_manual)) || dut.status_done);
      // F6: a refused START leaves CMD as it was.
      QSPI_REFUSED_KEEPS_CMD: assert (!(p_start_wr && !start_took) ||
                                      ($stable(dut.cmd_opcode) && $stable(dut.cmd_dummy) && $stable(dut.cmd_dir) &&
                                       $stable(dut.cmd_addr_en) && $stable(dut.cmd_data_en) && $stable(dut.cmd_target)));
      // F8: CTRL holds while the engine runs a transfer (and one is starting).
      QSPI_CTRL_STABLE_BUSY:  assert (!$past(dut.engine_busy) ||
                                      ($stable(dut.ctrl_cpol) && $stable(dut.ctrl_cpha) && $stable(dut.ctrl_quad_mode) &&
                                       $stable(dut.ctrl_clkdiv)));
    end

    // F3: modes 0 and 3 both have the device sample on the rising SCK edge,
    // so driven SIO must not change, or stop being driven, in the cycle SCK
    // rises.
    if ($past(init_done) && $past(HRESETn)) begin
      QSPI_TX_STABLE_AT_SAMPLE: assert (!($rose(qspi_sck_o) && ce_low && $past(qspi_sio_oe) != 4'b0000 &&
                                        ((qspi_sio_o & qspi_sio_oe) != ($past(qspi_sio_o) & qspi_sio_oe) ||
                                         qspi_sio_oe != $past(qspi_sio_oe))));
    end

`ifdef TCEM
    // F4: every PSRAM transfer, whatever the configuration or access pattern.
    QSPI_TCEM: assert (!(qspi_ce_n_o == 2'b10) || ce_run <= TCEM_CYCLES);
`endif
  end

  // ---- Covers ------------------------------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin
    COVER_STREAM:      cover (continuing);
    COVER_QUAD_READ:   cover (q_state == ST_DATA && q_quad && q_dir);
    COVER_WINDOW_ERR:  cover (HRESP && dp_ours && dut.mem_error_pending);
    COVER_INIT_DONE:   cover (dut.status_init_done);
    COVER_SINGLE_READ_NOR: cover (q_state == ST_DATA && !q_quad && q_dir && qspi_ce_n_o == 2'b01);
    COVER_NOR_BLOCKED: cover (dut.start_blocked_flash);
    COVER_WINDOW_NOR:  cover (dut.mapped_core_start && dut.memcfg_target);
    COVER_INIT_CLEARED: cover ($past(dut.status_init_done) && !dut.status_init_done);
`ifdef TCEM
    // The NOR may still run single-bit; it has no tCEM.
    COVER_NOR_SPI_LONG:  cover (qspi_ce_n_o == 2'b01 && !q_quad && ce_run > TCEM_CYCLES);
    // The longest PSRAM transfer the policy allows gets near the limit.
    COVER_PSRAM_LONG:    cover (qspi_ce_n_o == 2'b10 && ce_run >= 8'd60);
    COVER_MODE3_WRITE:   cover (dut.u_qspi.cpha_latched && q_state == ST_DATA && !q_dir);
`endif
  end

endmodule

`default_nettype wire
