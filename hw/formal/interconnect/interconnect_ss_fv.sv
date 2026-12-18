// Formal harness for interconnect_ss (hw/rtl/interconnect_ss.sv)
//
// The interconnect is checked from both sides with hw/formal/ahb_lite_pc:
//   - CPU port: it is a subordinate. Manager rules (ERRM) are assumed of the
//     CPU, and the response it returns (ERRS) is proven - including the
//     default subordinate's response to unmapped addresses (IHI 0033C 4.2.1).
//   - Each peripheral port: it is the manager. What it forwards (ERRM,
//     including that each peripheral sees its own HREADYOUT back while it owns
//     the data phase) is proven; the peripherals' responses (ERRS) are assumed.
//
// On top of that, the address decode is checked against the map firmware
// uses (sw/src/config.h AHB_*_BASE, sw/src/debug/debug.h AHB_DEBUG_BASE),
// written out independently below, and the response mux against a reference
// data-phase tracker.
//
// Define DEBUG_PERIPH for the 6-slot fabric (adds the ahb_debug slot).

`default_nettype none

`ifdef DEBUG_PERIPH
  `define FV_NS 6
`else
  `define FV_NS 5
`endif

module interconnect_ss_fv (
  input wire                     HCLK,
  input wire                     HRESETn,
  input wire [31:0]              HADDR,
  input wire [2:0]               HBURST,
  input wire                     HMASTLOCK,
  input wire [3:0]               HPROT,
  input wire [2:0]               HSIZE,
  input wire [1:0]               HTRANS,
  input wire [31:0]              HWDATA,
  input wire                     HWRITE,
  // Every peripheral's response is free, constrained only by AHB-Lite.
  input wire [`FV_NS-1:0][31:0]  s_HRDATA,
  input wire [`FV_NS-1:0]        s_HREADYOUT,
  input wire [`FV_NS-1:0]        s_HRESP
);

  localparam int NS   = `FV_NS;
  localparam int NONE = NS;          // "no slot": the default subordinate

  // ---- Reference address map (firmware's view) -----------------------------
  // Slot order matches interconnect_ss's SLOT_* numbering.
  // The SPI slave (AHB_SPI_S_BASE, 0x8000_7000) is no longer in the SoC, so
  // that window is unmapped and must get the default subordinate's ERROR.
  localparam logic [31:0] BASE [6] = '{
    32'h8000_3000,   // 0 UART        AHB_UART_BASE
    32'h8000_4000,   // 1 GPIO        AHB_GPIO_BASE
    32'h8000_5000,   // 2 QSPI        AHB_QSPI_BASE
    32'h8000_6000,   // 3 SPI master  AHB_SPI_M_BASE
    32'h8001_0000,   // 4 external    AHB_EXT_BASE
    32'hf000_2000    // 5 debug       AHB_DEBUG_BASE (DEBUG_PERIPH only)
  };
  localparam logic [31:0] SIZE [6] = '{
    32'h1000, 32'h1000, 32'h1000, 32'h1000, 32'h1_0000, 32'h1000
  };

  // The QSPI memory window (AHB_QSPI_MEM_BASE, 8 MiB): a second select on the
  // QSPI port (qpsi_HMEMSEL), answered by the same peripheral as its registers.
  localparam int unsigned  QMEM_SLOT = 2;
  localparam logic [31:0]  QMEM_BASE = 32'h8002_0000;
  localparam logic [31:0]  QMEM_SIZE = 32'h0080_0000;

  function automatic logic in_qmem(input logic [31:0] addr);
    return addr >= QMEM_BASE && addr - QMEM_BASE < QMEM_SIZE;
  endfunction

  function automatic int unsigned ref_slot(input logic [31:0] addr);
    for (int i = 0; i < NS; i++)
      if (addr >= BASE[i] && addr - BASE[i] < SIZE[i]) return i;
    if (in_qmem(addr)) return QMEM_SLOT;
    return NONE;
  endfunction

  // ---- DUT -----------------------------------------------------------------

  wire [31:0] HRDATA;
  wire        HREADY, HRESP;

  wire [31:0] s_HADDR     [NS];
  wire [2:0]  s_HBURST    [NS];
  wire        s_HMASTLOCK [NS];
  wire [3:0]  s_HPROT     [NS];
  wire [2:0]  s_HSIZE     [NS];
  wire [1:0]  s_HTRANS    [NS];
  wire [31:0] s_HWDATA    [NS];
  wire        s_HWRITE    [NS];
  wire        s_HREADYIN  [NS];
  wire        s_HSEL      [NS];
  wire        qmem_sel;            // qpsi_HMEMSEL
  wire [22:0] qmem_addr;           // qpsi_HMEMADDR
  wire        s_SEL       [NS];    // the peripheral is selected, by either select

`define FV_SLOT(P, I)                                                      \
    .P``_HADDR(s_HADDR[I]),         .P``_HBURST(s_HBURST[I]),              \
    .P``_HMASTLOCK(s_HMASTLOCK[I]), .P``_HPROT(s_HPROT[I]),                \
    .P``_HSIZE(s_HSIZE[I]),         .P``_HTRANS(s_HTRANS[I]),              \
    .P``_HWDATA(s_HWDATA[I]),       .P``_HWRITE(s_HWRITE[I]),              \
    .P``_HREADYIN(s_HREADYIN[I]),   .P``_HSEL(s_HSEL[I]),                  \
    .P``_HRDATA(s_HRDATA[I]),       .P``_HREADYOUT(s_HREADYOUT[I]),        \
    .P``_HRESP(s_HRESP[I])

  interconnect_ss dut (
    .HCLK, .HRESETn,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADY, .HRESP,
    `FV_SLOT(uart,       0),
    `FV_SLOT(gpio_ctrl,  1),
    `FV_SLOT(qpsi,       2),
    .qpsi_HMEMSEL(qmem_sel), .qpsi_HMEMADDR(qmem_addr),
    `FV_SLOT(spi_m,      3),
    `FV_SLOT(ext_periph, 4)
`ifdef DEBUG_PERIPH
    ,
    `FV_SLOT(debug,      5)
`endif
  );

`undef FV_SLOT

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;
  // Reset in the first cycle; after that it may reassert at any time.
  always @(*) if (!init_done) assume (!HRESETn);

`ifdef FV_MAPPED_ONLY
  // Waiver task: no NONSEQ/SEQ to an unmapped address, which takes the
  // default subordinate out of play so the rest of the fabric can be proven
  // while its known ERROR-shape bug stands (see hw/formal/README.md).
  always @(*) assume (!HTRANS[1] || ref_slot(HADDR) != NONE);
`endif

  // CPU port: the interconnect is the subordinate.
  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b0),
    .ERRM_PropertyType (1),   // assume a legal CPU
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),   // prove the response it returns
    .RECS_PropertyType (2),
    .AUXS_PropertyType (2)
  ) u_pc_cpu (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(1'b1),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY, .HREADYOUT(HREADY), .HRESP
  );

  // Peripheral ports: the interconnect is the manager.
  for (genvar i = 0; i < NS; i++) begin : g_slot
    ahb_lite_pc #(
      .AHBLitePC_Master  (1'b0),
      // Manager rules on these ports are implied, not separately proven, in
      // the unbounded tasks: XBAR_FANOUT proves each port carries the CPU's
      // address phase and write data unchanged, the CPU's checker assumes
      // every ERRM rule of them, and the one thing the interconnect adds -
      // routing HREADY back - is XBAR_ROUTE_READY. FV_SLOT_ERRM turns the
      // port-side ERRM checks on as a bounded cross-check (task ports_bmc).
`ifdef FV_SLOT_ERRM
      .ERRM_PropertyType (0),
`else
      .ERRM_PropertyType (2),
`endif
      .RECM_PropertyType (2),
      .AUXM_PropertyType (2),
      .ERRS_PropertyType (1),   // assume a legal peripheral
      .RECS_PropertyType (2),
      .AUXS_PropertyType (2)
    ) u_pc (
      .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(s_SEL[i]),
      .HADDR(s_HADDR[i]), .HTRANS(s_HTRANS[i]), .HWRITE(s_HWRITE[i]),
      .HSIZE(s_HSIZE[i]), .HBURST(s_HBURST[i]), .HPROT(s_HPROT[i]),
      .HMASTLOCK(s_HMASTLOCK[i]), .HWDATA(s_HWDATA[i]), .HRDATA(s_HRDATA[i]),
      .HREADY(s_HREADYIN[i]), .HREADYOUT(s_HREADYOUT[i]), .HRESP(s_HRESP[i])
    );
  end

  // ---- Reference data phase ----------------------------------------------------

  int unsigned r_slot;      // slot that owns the current data phase, or NONE
  logic        r_active;    // that data phase is a NONSEQ/SEQ (not IDLE/BUSY)
  int unsigned r_slot_p = NONE;   // r_slot one cycle ago (NONE across reset)

  always @(posedge HCLK) r_slot_p <= HRESETn ? r_slot : NONE;

  always @(posedge HCLK) begin
    if (!HRESETn) begin
      r_slot   <= NONE;
      r_active <= 1'b0;
    end else if (HREADY) begin
      r_slot   <= ref_slot(HADDR);
      r_active <= HTRANS[1];
    end
  end

  wire [NS-1:0] hsel_vec;
  for (genvar i = 0; i < NS; i++) begin : g_hsel
    assign s_SEL[i]    = s_HSEL[i] | (i == QMEM_SLOT ? qmem_sel : 1'b0);
    assign hsel_vec[i] = s_SEL[i];
  end

  // ---- Functional properties -----------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin
    // 4.2: one select at most.
    XBAR_HSEL_ONEHOT: assert ($onehot0(hsel_vec));
    // The QSPI window: selected exactly for its 8 MiB, never with the register
    // select, and HMEMADDR is the offset into the window.
    XBAR_QMEM_SEL:  assert (qmem_sel == in_qmem(HADDR));
    XBAR_QMEM_EXCL: assert (!(qmem_sel && s_HSEL[QMEM_SLOT]));
    if (qmem_sel) XBAR_QMEM_ADDR: assert (qmem_addr == 23'(HADDR - QMEM_BASE));

    if (r_slot != NONE) begin
      // 4.3: the owning peripheral's response and read data reach the CPU.
      XBAR_ROUTE_READY: assert (HREADY == s_HREADYOUT[r_slot]);
      XBAR_ROUTE_RESP:  assert (HRESP  == s_HRESP[r_slot]);
      XBAR_ROUTE_RDATA: assert (HRDATA == s_HRDATA[r_slot]);
    end else if (r_active) begin
      // 4.2.1: NONSEQ/SEQ to an unmapped address gets ERROR from the default
      // subordinate (its two-cycle shape is ERRS_ERROR_* on u_pc_cpu).
      XBAR_DEFAULT_ERROR: assert (HRESP);
    end else begin
      // 4.2.1: IDLE/BUSY to an unmapped address gets a zero-wait OKAY.
      XBAR_DEFAULT_IDLE:  assert (HREADY && !HRESP);
    end

    // Induction invariants: the DUT's registered data-phase state matches
    // the reference tracker.
    INV_INVALID: assert (dut.invalid_addr_r == (r_slot == NONE && r_active));
    INV_PC_DPHASE: assert (u_pc_cpu.dphase == r_active);
  end

  // Per-slot checks, one scope per slot so each assertion has its own name.
  for (genvar i = 0; i < NS; i++) begin : g_chk
    always @(posedge HCLK) if (init_done && HRESETn) begin
      // 4.2: each select decodes exactly the window firmware uses. The QSPI
      // memory window has its own select (XBAR_QMEM_SEL), not HSEL.
      XBAR_DECODE: assert (s_HSEL[i] == (ref_slot(HADDR) == i && !in_qmem(HADDR)));
      // Address phase, write data and HREADY reach every peripheral as is.
      XBAR_FANOUT: assert (s_HADDR[i] == HADDR && s_HTRANS[i] == HTRANS &&
                           s_HWRITE[i] == HWRITE && s_HSIZE[i] == HSIZE &&
                           s_HBURST[i] == HBURST && s_HPROT[i] == HPROT &&
                           s_HMASTLOCK[i] == HMASTLOCK && s_HWDATA[i] == HWDATA &&
                           s_HREADYIN[i] == HREADY);
      INV_MUX_SEL: assert (dut.mux_sel[i] == (r_slot == i));

      // Each port checker sees the CPU's address phase, so its data-phase
      // view is the reference tracker's restricted to this slot. These are
      // the states its ERRS assumptions depend on.
      INV_SLOT_DPHASE: assert (g_slot[i].u_pc.dphase      == (r_slot == i &&  r_active));
      INV_SLOT_IDLE:   assert (g_slot[i].u_pc.idle_dphase == (r_slot == i && !r_active));
      INV_SLOT_DSEL:   assert (g_slot[i].u_pc.dphase_sel  == (r_slot == i));
      INV_SLOT_PDSEL:  assert (g_slot[i].u_pc.p_dsel      == (r_slot_p == i));
      INV_SLOT_HIST:   assert (g_slot[i].u_pc.past_valid == u_pc_cpu.past_valid &&
                               g_slot[i].u_pc.p_rstn     == u_pc_cpu.p_rstn &&
                               g_slot[i].u_pc.p_ready    == u_pc_cpu.p_ready);
      // While this slot owned the previous data phase, its response was the
      // bus response.
      if (g_slot[i].u_pc.p_dsel)
        INV_SLOT_PRESP: assert (g_slot[i].u_pc.p_resp == u_pc_cpu.p_resp &&
                                g_slot[i].u_pc.p_rdy  == u_pc_cpu.p_rdy &&
                                g_slot[i].u_pc.p_dphase == u_pc_cpu.p_dphase);
    end
  end

endmodule

`undef FV_NS
`default_nettype wire
