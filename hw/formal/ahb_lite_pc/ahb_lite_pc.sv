// AHB-Lite protocol checker - open-source, formal-capable
//
// Interface and parameter scheme follow the AHB-Lite protocol checker that
// Arm documents in the Cortex-M System Design Kit TRM, ARM DDI 0479B
// (Non-Confidential), section 7.2 "AHB-Lite protocol checker" (AhbLitePC.v):
// the same port list, AHBLitePC_Master / AHBLitePC_Interconnect, and the six
// rule groups ERRM / RECM / AUXM (manager side) and ERRS / RECS / AUXS
// (subordinate side), each 0 = check (assert), 1 = assume, 2 = ignore.
//
// None of Arm's checker source is used - it is licensed with the CMSDK and is
// not public. Every rule below is written from the public protocol
// specification, ARM IHI 0033C "AMBA AHB Protocol Specification"
// (Non-Confidential), and each one cites the section it comes from. Rule names
// use Arm's ERRM_/ERRS_/RECM_/RECS_/AUX*_ convention but are our own.
//
// Written for SymbiYosys (yosys + yosys-slang) and for simulation. Immediate
// assertions only, so it needs nothing beyond what open-source yosys reads.
// The AUX* X-propagation checks are simulation-only: formal is two-valued.
//
// Usage, as in DDI 0479B table 7-6:
//   DUT is a subordinate: AHBLitePC_Master=0, ERRM=1 (assume), ERRS=0 (check)
//   DUT is a manager:     AHBLitePC_Master=1, ERRM=0 (check),  ERRS=1 (assume)
//
// Rule list and spec references: hw/formal/README.md.

`default_nettype none

// Formal mode on FORMAL, or on AHBPC_FORMAL for designs whose other sources
// must not see FORMAL (picorv32's built-in formal block, for one).
`ifdef FORMAL
  `define AHBPC_IS_FORMAL
`endif
`ifdef AHBPC_FORMAL
  `define AHBPC_IS_FORMAL
`endif

`ifdef AHBPC_IS_FORMAL
  `define AHBPC_RULE(KIND, NAME, EXPR)                  \
    if ((KIND) == 0) begin                              \
      NAME: assert (EXPR);                              \
    end else if ((KIND) == 1) begin                     \
      NAME``__assumed: assume (EXPR);                   \
    end
`else
  `define AHBPC_RULE(KIND, NAME, EXPR)                  \
    if ((KIND) != 2 && !(EXPR))                         \
      $error("%m: AHB-Lite rule %s violated", `"NAME`");
`endif

module ahb_lite_pc #(
  parameter int ADDR_WIDTH             = 32,
  parameter int DATA_WIDTH             = 32,
  // 0: checker sits on a subordinate port (HSELx/HREADYOUT meaningful).
  // 1: checker sits on a manager port (HSELx and HREADYOUT are ignored; the
  //    manager sees the combined response on HREADY/HRESP).
  parameter bit AHBLitePC_Master       = 1'b0,
  // Subordinate side only. 0: general bus connection - the bus HREADY must be
  // this subordinate's own HREADYOUT while it owns the data phase
  // (ERRM_HREADY_ROUTE). 1: multi-layer interconnect termination, where that
  // relation does not hold, so the rule is not applied.
  parameter bit AHBLitePC_Interconnect = 1'b0,
  parameter int ERRM_PropertyType      = 0,
  parameter int RECM_PropertyType      = 0,
  parameter int AUXM_PropertyType      = 0,
  parameter int ERRS_PropertyType      = 0,
  parameter int RECS_PropertyType      = 0,
  parameter int AUXS_PropertyType      = 0,
  // RECS_MAX_WAIT bound. IHI 0033C 5.1.2: every subordinate should have a
  // predetermined maximum number of wait states.
  parameter int MAX_WAIT_STATES        = 16
) (
  input wire                  HCLK,
  input wire                  HRESETn,
  input wire                  HCLKEN,     // tie 1 when unused
  input wire                  HSELx,      // tie 1 on a manager port
  input wire [ADDR_WIDTH-1:0] HADDR,
  input wire [1:0]            HTRANS,
  input wire                  HWRITE,
  input wire [2:0]            HSIZE,
  input wire [2:0]            HBURST,
  input wire [3:0]            HPROT,
  input wire                  HMASTLOCK,
  input wire [DATA_WIDTH-1:0] HWDATA,
  input wire [DATA_WIDTH-1:0] HRDATA,
  input wire                  HREADY,     // bus HREADY (HREADYIN at a subordinate)
  input wire                  HREADYOUT,  // tie to HREADY on a manager port
  input wire                  HRESP
);

  // ---- Encodings (IHI 0033C 3.2, 3.6) ---------------------------------------
  localparam logic [1:0] IDLE   = 2'b00;
  localparam logic [1:0] BUSY   = 2'b01;
  localparam logic [1:0] NONSEQ = 2'b10;
  localparam logic [1:0] SEQ    = 2'b11;

  localparam logic [2:0] SINGLE = 3'b000;
  localparam logic [2:0] INCR   = 3'b001;

  localparam int NUM_LANES = DATA_WIDTH / 8;
  localparam int MAX_SIZE  = $clog2(NUM_LANES);   // largest legal HSIZE

  // ---- Helpers -------------------------------------------------------------

  function automatic logic is_wrap(input logic [2:0] burst);
    return burst[0] == 1'b0 && burst != SINGLE;    // WRAP4 / WRAP8 / WRAP16
  endfunction

  function automatic logic is_fixed(input logic [2:0] burst);
    return burst[2:1] != 2'b00;                    // 4, 8 or 16 beats
  endfunction

  function automatic int unsigned burst_beats(input logic [2:0] burst);
    case (burst[2:1])
      2'b01:   return 4;
      2'b10:   return 8;
      2'b11:   return 16;
      default: return 1;
    endcase
  endfunction

  function automatic logic aligned(input logic [ADDR_WIDTH-1:0] addr,
                                   input logic [2:0] size);
    logic [ADDR_WIDTH-1:0] low_mask;
    low_mask = (ADDR_WIDTH'(1) << size) - ADDR_WIDTH'(1);
    return (addr & low_mask) == '0;
  endfunction

  // Address of the beat after `addr` in a burst of type `burst` (IHI 0033C 3.6).
  function automatic logic [ADDR_WIDTH-1:0] next_beat_addr(
      input logic [ADDR_WIDTH-1:0] addr, input logic [2:0] size,
      input logic [2:0] burst);
    logic [ADDR_WIDTH-1:0] incr, wrap_mask, step;
    step = ADDR_WIDTH'(1) << size;
    incr = addr + step;
    if (!is_wrap(burst)) return incr;
    // Wrap boundary = beats * transfer size bytes.
    wrap_mask = (ADDR_WIDTH'(burst_beats(burst)) << size) - ADDR_WIDTH'(1);
    return (addr & ~wrap_mask) | (incr & wrap_mask);
  endfunction

  // Byte lanes a transfer drives (IHI 0033C 6.1, 6.2 little-endian lanes).
  function automatic logic [DATA_WIDTH-1:0] lane_bits(
      input logic [ADDR_WIDTH-1:0] addr, input logic [2:0] size);
    logic [DATA_WIDTH-1:0] bits;
    int unsigned first, count;
    bits  = '0;
    count = 1 << size;
    first = (MAX_SIZE == 0) ? 0 : (addr[$clog2(NUM_LANES)-1:0] & ~(count - 1));
    for (int b = 0; b < NUM_LANES; b++)
      if (b >= first && b < first + count) bits[b*8 +: 8] = 8'hff;
    return bits;
  endfunction

  // ---- Views of the port ---------------------------------------------------

  // On a manager port the manager always "selects" the bus and sees the
  // combined response; on a subordinate port HSELx and HREADYOUT are its own.
  wire sel = AHBLitePC_Master ? 1'b1   : HSELx;
  wire rdy = AHBLitePC_Master ? HREADY : HREADYOUT;

  // ---- History, advanced only on enabled clock edges ------------------------

  logic                  past_valid = 1'b0;
  logic                  p_rstn;
  logic [1:0]            p_trans;
  logic [ADDR_WIDTH-1:0] p_addr;
  logic                  p_write;
  logic [2:0]            p_size, p_burst;
  logic [3:0]            p_prot;
  logic                  p_lock;
  logic [DATA_WIDTH-1:0] p_wdata;
  logic                  p_ready, p_rdy, p_resp;

  // Data phase owned by this port (NONSEQ/SEQ accepted while selected).
  logic                  dphase, dphase_write, dphase_sel;
  logic [ADDR_WIDTH-1:0] dphase_addr;
  logic [2:0]            dphase_size;
  logic                  idle_dphase;      // selected IDLE/BUSY was accepted
  logic                  p_dphase;

  // Burst tracking for the manager-side rules.
  logic                  burst_active;
  logic [2:0]            burst_type;
  logic                  burst_write;
  logic [2:0]            burst_size;
  logic [3:0]            burst_prot;
  logic [ADDR_WIDTH-1:0] burst_last_addr, burst_start_addr;
  logic [4:0]            beats_left;       // remaining beats of a fixed burst
  logic                  burst_err;        // an ERROR was received in this burst

  int unsigned           wait_count;

  always @(posedge HCLK) if (HCLKEN) begin
    past_valid <= 1'b1;
    p_rstn  <= HRESETn;
    p_trans <= HTRANS;   p_addr  <= HADDR;   p_write <= HWRITE;
    p_size  <= HSIZE;    p_burst <= HBURST;  p_prot  <= HPROT;
    p_lock  <= HMASTLOCK;
    p_wdata <= HWDATA;
    p_ready <= HREADY;   p_rdy   <= rdy;     p_resp  <= HRESP;
    p_dphase <= dphase;

    if (!HRESETn) begin
      dphase       <= 1'b0;
      dphase_write <= 1'b0;
      dphase_sel   <= 1'b0;
      // Out of reset the bus is in an IDLE data phase (7.1.2: managers
      // drive IDLE during reset), so a manager is owed a zero-wait OKAY.
      // A subordinate port was not selected by it.
      idle_dphase  <= AHBLitePC_Master;
      burst_active <= 1'b0;
      burst_err    <= 1'b0;
      beats_left   <= '0;
      wait_count   <= 0;
    end else begin
      if (dphase && !rdy && !HRESP) wait_count <= wait_count + 1;
      else                          wait_count <= 0;

      if (dphase && HRESP) burst_err <= 1'b1;

      if (HREADY) begin
        // Address phase is accepted: it becomes the next data phase.
        dphase       <= sel && HTRANS[1];
        dphase_write <= HWRITE;
        dphase_addr  <= HADDR;
        dphase_size  <= HSIZE;
        dphase_sel   <= sel;
        idle_dphase  <= sel && !HTRANS[1];

        case (HTRANS)
          NONSEQ: begin
            // On a subordinate port only bursts addressed to it are tracked:
            // a burst never crosses a decode boundary (4.2), so every beat
            // stays here, and any ERROR in it is this port's own HRESP.
            burst_active     <= HBURST != SINGLE && sel;
            burst_type       <= HBURST;
            burst_write      <= HWRITE;
            burst_size       <= HSIZE;
            burst_prot       <= HPROT;
            burst_last_addr  <= HADDR;
            burst_start_addr <= HADDR;
            beats_left       <= is_fixed(HBURST) ? 5'(burst_beats(HBURST) - 1) : '0;
            burst_err        <= 1'b0;
          end
          SEQ: begin
            burst_last_addr <= HADDR;
            if (is_fixed(burst_type)) begin
              beats_left <= beats_left - 5'd1;
              if (beats_left == 5'd1) burst_active <= 1'b0;
            end
          end
          IDLE:    burst_active <= 1'b0;
          default: ;                      // BUSY: burst continues
        endcase
      end
    end
  end

  // Cycle-level conditions shared by several rules.
  wire hist     = past_valid && p_rstn && HRESETn;
  // The previous cycle was a wait state that was not the first cycle of an
  // ERROR: the manager must hold its address phase (IHI 0033C 3.7).
  // A subordinate port only sees its own HRESP, which is the bus response
  // only while it owns the data phase - otherwise another subordinate may be
  // mid-ERROR, when the manager is free to change the address phase (3.7.2).
  // So on a subordinate port the rule applies only to its own data phases.
  logic p_dsel;
  always @(posedge HCLK) if (HCLKEN) p_dsel <= HRESETn && dphase_sel;
  wire held     = hist && !p_ready && !p_resp && (AHBLitePC_Master || p_dsel);
  wire p_held_addr = (p_trans == NONSEQ) || (p_trans == SEQ) ||
                     (p_trans == BUSY && p_burst != INCR);

  // ---- Rules -----------------------------------------------------------------

  always @(posedge HCLK) if (HCLKEN) begin

    // ===== ERRM: manager-generated signals ===================================

    // 7.1.2 - during reset the manager drives HTRANS = IDLE.
    `AHBPC_RULE(ERRM_PropertyType, ERRM_HTRANS_RESET,
                HRESETn || HTRANS == IDLE)

    if (HRESETn) begin
      // 3.4 - HSIZE must not exceed the data bus width.
      `AHBPC_RULE(ERRM_PropertyType, ERRM_HSIZE_WIDTH,
                  HTRANS == IDLE || HSIZE <= 3'(MAX_SIZE))

      // 3.6 - transfers are aligned to their size.
      `AHBPC_RULE(ERRM_PropertyType, ERRM_HADDR_ALIGN,
                  !HTRANS[1] || aligned(HADDR, HSIZE))

      // 3.2 - a SINGLE burst is one NONSEQ: no BUSY or SEQ.
      `AHBPC_RULE(ERRM_PropertyType, ERRM_SINGLE_NONSEQ,
                  HTRANS == IDLE || HBURST != SINGLE || HTRANS == NONSEQ)

      // 3.2 - BUSY and SEQ only occur inside a burst started by NONSEQ.
      `AHBPC_RULE(ERRM_PropertyType, ERRM_SEQ_IN_BURST,
                  !sel || !(HTRANS == SEQ || HTRANS == BUSY) || burst_active)

      if (burst_active && (HTRANS == SEQ || HTRANS == BUSY)) begin
        // 3.2, 3.4, 3.8 / table 2-2 - control is constant through a burst.
        `AHBPC_RULE(ERRM_PropertyType, ERRM_BURST_CTRL,
                    HWRITE == burst_write && HSIZE == burst_size &&
                    HBURST == burst_type  && HPROT == burst_prot)

        // 3.2 - SEQ (and BUSY, which shows the next beat) addresses follow
        // the previous beat by the transfer size, wrapping for WRAPx.
        `AHBPC_RULE(ERRM_PropertyType, ERRM_BURST_ADDR,
                    HADDR == next_beat_addr(burst_last_addr, burst_size, burst_type))

        // 4.2 - incrementing bursts do not cross a 1KB boundary.
        `AHBPC_RULE(ERRM_PropertyType, ERRM_BURST_1KB,
                    is_wrap(burst_type) ||
                    HADDR[ADDR_WIDTH-1:10] == burst_start_addr[ADDR_WIDTH-1:10])
      end

      // 3.6.2 - a fixed-length burst runs to its length; only an ERROR lets
      // the manager end it early. A multi-layer interconnect may terminate
      // bursts itself (3.6.2, DDI 0479B table 7-6), so the rule is not
      // applied with AHBLitePC_Interconnect=1.
      if (!AHBLitePC_Interconnect) begin
        `AHBPC_RULE(ERRM_PropertyType, ERRM_BURST_LENGTH,
                    !(sel && burst_active && is_fixed(burst_type) && beats_left != 0 &&
                      !burst_err && (HTRANS == IDLE || HTRANS == NONSEQ)))
      end

      // 3.6.2, 3.7.2 - during the two-cycle ERROR the manager either cancels
      // the transfer waiting in its address phase (HTRANS to IDLE; the
      // address may then change) or leaves it unchanged.
      if (hist && !p_ready && p_resp && (AHBLitePC_Master || p_dsel) && p_held_addr) begin
        `AHBPC_RULE(ERRM_PropertyType, ERRM_ERROR_CANCEL,
                    HTRANS == IDLE ||
                    (HTRANS == p_trans && HADDR == p_addr && HWRITE == p_write &&
                     HSIZE == p_size && HBURST == p_burst && HPROT == p_prot &&
                     HMASTLOCK == p_lock))
      end

      if (held) begin
        // 3.7.1 - transfer type changes allowed during wait states:
        // IDLE->NONSEQ, BUSY->SEQ (fixed burst), BUSY->anything (INCR).
        `AHBPC_RULE(ERRM_PropertyType, ERRM_HTRANS_WAIT,
                    (p_trans == IDLE)                       ? (HTRANS == IDLE || HTRANS == NONSEQ) :
                    (p_trans == BUSY && p_burst == INCR)    ? 1'b1 :
                    (p_trans == BUSY)                       ? (HTRANS == BUSY || HTRANS == SEQ) :
                                                              (HTRANS == p_trans))

        // 3.7.2, 3.4, 3.8 - address and control held while waited, except
        // for IDLE and an INCR burst's BUSY.
        if (p_held_addr) begin
          `AHBPC_RULE(ERRM_PropertyType, ERRM_HADDR_WAIT, HADDR == p_addr)
          `AHBPC_RULE(ERRM_PropertyType, ERRM_CTRL_WAIT,
                      HWRITE == p_write && HSIZE == p_size && HBURST == p_burst &&
                      HPROT == p_prot && HMASTLOCK == p_lock)
        end
      end

      // 6.1.1 - write data held until HREADY completes the data phase. Only
      // the lanes the transfer uses must be driven (6.1.1).
      if (hist && !p_ready && dphase && dphase_write && p_dphase) begin
        `AHBPC_RULE(ERRM_PropertyType, ERRM_HWDATA_WAIT,
                    ((HWDATA ^ p_wdata) & lane_bits(dphase_addr, dphase_size)) == '0)
      end

      // 4.3 - the read-data/response multiplexor returns the response of the
      // subordinate that owns the data phase. Not manager-generated, but it
      // is part of the environment a subordinate assumes, so it sits here.
      if (!AHBLitePC_Master && !AHBLitePC_Interconnect && hist && dphase_sel) begin
        `AHBPC_RULE(ERRM_PropertyType, ERRM_HREADY_ROUTE, HREADY == HREADYOUT)
      end
    end

    // ===== RECM: manager recommendations =====================================

    if (HRESETn) begin
      // 3.6 - IDLE addresses are recommended to be aligned too.
      `AHBPC_RULE(RECM_PropertyType, RECM_IDLE_ALIGN,
                  HTRANS != IDLE || HSIZE > 3'(MAX_SIZE) || aligned(HADDR, HSIZE))

      // 3.2 - a locked sequence is recommended to end with an IDLE transfer:
      // HMASTLOCK only falls after an IDLE was accepted while it was high.
      if (hist && p_lock && !HMASTLOCK) begin
        `AHBPC_RULE(RECM_PropertyType, RECM_LOCK_END_IDLE,
                    p_ready && p_trans == IDLE)
      end
    end

    // ===== ERRS: subordinate-generated signals ===============================

    // 7.1.2 - during reset the subordinate drives HREADYOUT high.
    `AHBPC_RULE(ERRS_PropertyType, ERRS_HREADYOUT_RESET, HRESETn || rdy)

    if (hist) begin
      // 3.2, 4.2.1 - IDLE and BUSY get a zero-wait OKAY.
      `AHBPC_RULE(ERRS_PropertyType, ERRS_IDLE_OKAY,
                  !idle_dphase || (rdy && !HRESP))

      // 5.1.3 - the first ERROR cycle (HRESP high, HREADYOUT low) is
      // followed by the second (HRESP high, HREADYOUT high).
      `AHBPC_RULE(ERRS_PropertyType, ERRS_ERROR_2ND_CYCLE,
                  !(p_dphase && p_resp && !p_rdy) || (HRESP && rdy))

      // 5.1.3 - an ERROR is always two cycles: HRESP high with HREADYOUT high
      // must be preceded, in the same data phase, by the first ERROR cycle.
      `AHBPC_RULE(ERRS_PropertyType, ERRS_ERROR_1ST_CYCLE,
                  !(dphase && HRESP && rdy) ||
                  (p_dphase && !p_ready && p_resp && !p_rdy))
    end

    // ===== RECS: subordinate recommendations =================================

    // 5.1.2 - a predetermined maximum number of wait states.
    `AHBPC_RULE(RECS_PropertyType, RECS_MAX_WAIT, wait_count <= MAX_WAIT_STATES)

`ifndef AHBPC_IS_FORMAL
    // ===== AUXM / AUXS: X checks (8.2), simulation only ======================
    if (HRESETn) begin
      `AHBPC_RULE(AUXM_PropertyType, AUXM_X_ALWAYS,
                  !$isunknown({HTRANS, HADDR, HMASTLOCK, HSELx, HREADY}))
      `AHBPC_RULE(AUXM_PropertyType, AUXM_X_CTRL,
                  HTRANS == IDLE || !$isunknown({HBURST, HPROT, HSIZE, HWRITE}))
      `AHBPC_RULE(AUXM_PropertyType, AUXM_X_HWDATA,
                  !(dphase && dphase_write) ||
                  !$isunknown(HWDATA & lane_bits(dphase_addr, dphase_size)))
      `AHBPC_RULE(AUXS_PropertyType, AUXS_X_RESP, !$isunknown({rdy, HRESP}))
      `AHBPC_RULE(AUXS_PropertyType, AUXS_X_HRDATA,
                  !(dphase && !dphase_write && rdy && !HRESP) ||
                  !$isunknown(HRDATA & lane_bits(dphase_addr, dphase_size)))
    end
`endif
  end

endmodule

`undef AHBPC_RULE
`undef AHBPC_IS_FORMAL
`default_nettype wire
