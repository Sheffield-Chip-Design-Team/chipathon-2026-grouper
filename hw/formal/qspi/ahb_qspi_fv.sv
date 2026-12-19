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
//        QSPI_TCEM (task tcem) CE#0 low for at most PSRAM_CE_MAX = 68 HCLK,
//                              for every configuration and access pattern;
//                              COVER_PSRAM_MAX reaches 68, so the bound is
//                              exact. 68 HCLK <= tCEM (8 us) for f >= 8.5 MHz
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

  localparam int TCEM_CYCLES     = 80;  // tCEM (8 us) at 10 MHz
  localparam int PSRAM_CE_MAX    = 68;  // the longest PSRAM CE# window (exact)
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
    // A window transfer is addressed by HMEMADDR (HADDR less the window
    // base in the SoC, so the low bits agree): the checker's byte-lane and
    // hold rules must see that address, not the register bus's.
    .HADDR(HMEMSEL ? HMEMADDR[11:0] : HADDR), .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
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
    // Proven at 68 (abc pdr, 46 min, 19 Dec 2026); COVER_PSRAM_MAX reaches it.
    QSPI_TCEM: assert (!(qspi_ce_n_o == 2'b10) || ce_run <= PSRAM_CE_MAX);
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
    // ... and reaches the proven bound exactly (step 74 from reset).
    COVER_PSRAM_MAX:     cover (qspi_ce_n_o == 2'b10 && ce_run >= PSRAM_CE_MAX);
    COVER_MODE3_WRITE:   cover (dut.u_qspi.cpha_latched && q_state == ST_DATA && !q_dir);
`endif
  end

`ifdef DATA
  // ---- Window data integrity (task data) -------------------------------------
  //
  // A device-side decoder follows every transfer the memory window starts
  // (h_manual low): it samples SIO on each rising SCK edge with CE# low, as
  // the PSRAM and the NOR do in modes 0 and 3, and splits the bits into
  // opcode, 24-bit address, wait cycles and data bytes. The width is the mode
  // latched at START (QSPI_OE_MODE proves the pins follow it). The wait count
  // is MEMCFG.DUMMY for a QPI 0xEB read and 0 otherwise; read data is any
  // value (qspi_sio_i is free), taken as the controller sees it on the same
  // edge. Against the AHB data phase being served:
  //   QSPI_DATA_OPCODE    0x02 for a write; 0xEB (QPI) or 0x03 (single-bit)
  //                       for a read
  //   QSPI_DATA_ADDR      the address sent is the HMEMADDR of the access
  //   QSPI_DATA_IN_RANGE  every data byte on the wire is a byte of the access
  //                       in its data phase (none extra, none of another
  //                       access, none past the top of the array), in the
  //                       access's direction
  //   QSPI_DATA_WRITE     each written byte equals HWDATA in that byte's lane
  //   QSPI_DATA_COMPLETE  an OKAY response comes only after every byte of the
  //                       access has crossed the wire
  //   QSPI_DATA_READ      HRDATA carries each byte read, in its own lane
  //   QSPI_DATA_WHOLE_BYTES  CE# never rises part-way through a data byte
  // Streams are covered: the decoder's byte address runs on across words, and
  // each word is checked against its own data phase. No data byte goes past
  // the top of the 8 MiB array (device address bit 23 stays 0): the APS6404L
  // datasheet does not say what a burst does there, so the window must not
  // stream from 0x7F_FFFF to 0x00_0000.

  logic        d_win, d_write;
  logic [22:0] d_addr;
  logic [2:0]  d_size;
  always @(posedge HCLK)
    if (!HRESETn) d_win <= 1'b0;
    else if (HREADYIN) begin
      d_win   <= HMEMSEL && HTRANS[1];
      d_addr  <= HMEMADDR;
      d_size  <= HSIZE;
      d_write <= HWRITE;
    end
  wire [22:0] d_bytes = (d_size == 3'd0) ? 23'd1 : (d_size == 3'd1) ? 23'd2 : 23'd4;
  wire [3:0]  d_lanes = (d_size == 3'd0) ? (4'b0001 << d_addr[1:0]) :
                        (d_size == 3'd1) ? (d_addr[1] ? 4'b1100 : 4'b0011) : 4'b1111;

  logic       sck_q, ce_low_q;
  logic [3:0] sio_o_q, sio_i_q;
  always @(posedge HCLK) begin
    sck_q    <= qspi_sck_o;
    ce_low_q <= ce_low;
    sio_o_q  <= qspi_sio_o;
    sio_i_q  <= qspi_sio_i;
  end
  wire rise  = ce_low && ce_low_q && qspi_sck_o && !sck_q;
  wire dv_on = ce_low && !h_manual;

  localparam logic [1:0] DV_CMD = 2'd0, DV_ADDR = 2'd1, DV_WAIT = 2'd2, DV_DATA = 2'd3;
  logic [1:0]  dv_st;
  logic [5:0]  dv_cnt;
  logic [7:0]  dv_op, dv_wait, dv_dummy;
  logic [23:0] dv_addr;
  logic [7:0]  dv_byte;
  logic [3:0]  dv_bits;
  always @(posedge HCLK)
    if (HRESETn && dut.mapped_core_start) dv_dummy <= dut.memcfg_dummy;

  wire [3:0]  dv_w       = q_quad ? 4'd4 : 4'd1;
  wire [7:0]  dv_op_n    = q_quad ? {dv_op[3:0], sio_o_q} : {dv_op[6:0], sio_o_q[0]};
  wire [23:0] dv_addr_n  = q_quad ? {dv_addr[19:0], sio_o_q} : {dv_addr[22:0], sio_o_q[0]};
  wire        dv_wr      = dv_op == 8'h02;
  wire [3:0]  dv_nib     = dv_wr ? sio_o_q : sio_i_q;
  wire [7:0]  dv_byte_n  = q_quad ? {dv_byte[3:0], dv_nib} : {dv_byte[6:0], dv_wr ? sio_o_q[0] : sio_i_q[1]};
  wire        cmd_end    = rise && dv_on && dv_st == DV_CMD  && dv_cnt == (q_quad ? 6'd1 : 6'd7);
  wire        addr_end   = rise && dv_on && dv_st == DV_ADDR && dv_cnt == (q_quad ? 6'd5 : 6'd23);
  wire        byte_end   = rise && dv_on && dv_st == DV_DATA && (dv_bits + dv_w == 4'd8);
  wire [22:0] byte_off   = dv_addr[22:0] - d_addr;
  wire [1:0]  byte_lane  = dv_addr[1:0];

  always @(posedge HCLK)
    if (!HRESETn || !dv_on) begin
      dv_st <= DV_CMD; dv_cnt <= 6'd0; dv_bits <= 4'd0; dv_op <= 8'h00;
    end else if (rise) begin
      if (dv_st == DV_CMD) begin
        dv_op  <= dv_op_n;
        dv_cnt <= cmd_end ? 6'd0 : dv_cnt + 6'd1;
        if (cmd_end) dv_st <= DV_ADDR;
      end else if (dv_st == DV_ADDR) begin
        dv_addr <= dv_addr_n;
        dv_cnt  <= addr_end ? 6'd0 : dv_cnt + 6'd1;
        if (addr_end) begin
          dv_wait <= (q_quad && dv_op == 8'hEB) ? dv_dummy : 8'd0;
          dv_st   <= ((q_quad && dv_op == 8'hEB) && dv_dummy != 8'd0) ? DV_WAIT : DV_DATA;
        end
      end else if (dv_st == DV_WAIT) begin
        dv_wait <= dv_wait - 8'd1;
        if (dv_wait == 8'd1) dv_st <= DV_DATA;
      end else begin
        dv_byte <= dv_byte_n;
        dv_bits <= byte_end ? 4'd0 : dv_bits + dv_w;
        if (byte_end) dv_addr <= dv_addr + 24'd1;
      end
    end

  // Bytes of the current data phase seen on the wire, and the read ones.
  logic [3:0]  seen;
  logic [31:0] rec;
  always @(posedge HCLK)
    if (!HRESETn || HREADYIN) seen <= 4'b0000;
    else if (byte_end) begin
      // Lane by lane: a variable-index write leaves 'x' fill bits that the
      // abc flow rejects.
      for (int l = 0; l < 4; l++)
        if (byte_lane == 2'(l)) begin
          seen[l]         <= 1'b1;
          rec[8*l +: 8]   <= dv_byte_n;
        end
    end

  wire done_ok = d_win && dp_ours && HREADYOUT && !HRESP;

  // The current data phase is served by continuing a stream.
  logic d_streamed;
  always @(posedge HCLK)
    if (!HRESETn || HREADYIN) d_streamed <= 1'b0;
    else if (continuing)      d_streamed <= 1'b1;

  always @(posedge HCLK) if (init_done && HRESETn) begin
    QSPI_DATA_OPCODE:   assert (!cmd_end || (d_win && dv_op_n == (d_write ? 8'h02 : (q_quad ? 8'hEB : 8'h03))));
    QSPI_DATA_ADDR:     assert (!addr_end || (d_win && dv_addr_n == {1'b0, d_addr}));
    QSPI_DATA_IN_RANGE: assert (!byte_end || (d_win && d_write == dv_wr && !dv_addr[23] && byte_off < d_bytes));
    QSPI_DATA_WRITE:    assert (!(byte_end && dv_wr) || dv_byte_n == 8'(HWDATA >> {byte_lane, 3'b000}));
    QSPI_DATA_COMPLETE: assert (!done_ok || (seen & d_lanes) == d_lanes);
    QSPI_DATA_READ:     assert (!(done_ok && !d_write) ||
                                (((HRDATA ^ rec) & {{8{d_lanes[3]}}, {8{d_lanes[2]}}, {8{d_lanes[1]}}, {8{d_lanes[0]}}}) == 32'h0));
    QSPI_DATA_WHOLE_BYTES: assert (!(ce_low_q && !ce_low && !h_manual && dv_st == DV_DATA) || dv_bits == 4'd0);
  end

  always @(posedge HCLK) if (init_done && HRESETn) begin
    COVER_DATA_QPI_READ_WORD:  cover (done_ok && !d_write && d_size == 3'd2 && q_quad);
    COVER_DATA_STREAM_READ:    cover (done_ok && !d_write && d_streamed);
    COVER_DATA_STREAM_WRITE:   cover (done_ok && d_write && d_streamed);
    COVER_DATA_BYTE_WRITE:     cover (done_ok && d_write && d_size == 3'd0 && d_addr[1:0] == 2'd3);
    COVER_DATA_HALF_READ:      cover (done_ok && !d_write && d_size == 3'd1 && d_addr[1]);
    COVER_DATA_NOR_SPI_READ:   cover (done_ok && !d_write && !q_quad);
  end
`endif

endmodule


`default_nettype wire
