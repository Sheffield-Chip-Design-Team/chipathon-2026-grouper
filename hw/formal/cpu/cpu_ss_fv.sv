// Formal harness for cpu_ss (hw/rtl/cpu_ss.sv), Hazard3 version.
//
// cpu_ss sits between Hazard3's single AHB5 port and three targets: a
// synchronous ROM, a single-port synchronous SRAM (one RAM read after a RAM
// write takes a wait state), and the peripheral AHB-Lite bus. It also holds
// the bank-switch register that swaps ROM and RAM and resets the CPU.
//
// Hazard3, its debug module and the JTAG DTM are replaced by free stand-ins
// (hazard3_stubs.sv). What is checked is cpu_ss's own logic, for every legal
// CPU and every debugger action:
//
//   CPU port         cpu_ss is a subordinate: the CPU's manager rules are
//                    assumed (ahb_lite_pc, reset = the CPU's own reset), the
//                    response cpu_ss returns is proven.
//   Peripheral port  cpu_ss is a manager: its manager rules are proven
//                    against any legal peripheral bus (reset = HRESETn).
//   ROM / RAM        behavioural models of rom_ss and ram_ss (one tracked
//                    word each, the rest arbitrary), and end-to-end checks
//                    that the CPU reads back what the memory holds and what
//                    it wrote.
//   Bank switch      a reference register written by the same transfers.
//
// A CPU reset can be requested at any time: by a bank switch, and by the
// debug module (ndmreset / hartreset), which the stub drives freely. cpu_ss
// applies it only once the bus is idle (#44): it stops taking address phases
// (HTRANS IDLE, nothing recorded), lets the data phase in flight finish, and
// resets the CPU on the edge it completes. The address phase the CPU presents
// in that last cycle is swallowed by the reset.
//
// Defines:
//   FV_NO_DM_RESET   the debug module never resets the CPU (debugger idle).
//   FV_NO_BS_INFLIGHT
//                    no transfer is accepted alongside a bank-switch write's
//                    data phase, so the reset it causes never cuts one off.

`default_nettype none

module cpu_ss_fv (
  input wire        HCLK,
  input wire        HRESETn,
  // Peripheral bus response: free, constrained by AHB-Lite.
  input wire [31:0] HRDATA,
  input wire        HREADY,
  input wire        HRESP,
  input wire        jtag_tck, jtag_tms, jtag_tdi,
  input wire [5:0]  irq,
  // Values the memory models return for words they do not track.
  input wire [31:0] rom_junk,
  input wire [31:0] ram_junk,
  // The tracked ROM and RAM words: chosen freely, then held (see below).
  input wire [7:0]  rom_t,
  input wire [31:0] rom_t_data,
  input wire [10:0] ram_t
);

  localparam int ROM_AW = 8;
  localparam int RAM_AW = 11;
  localparam logic [31:0] BANK_SWITCH_ADDR = 32'h7fff_fffc;

  // ---- DUT -----------------------------------------------------------------

  wire [ROM_AW-1:0] rom_addr;
  wire              rom_read;
  logic [31:0]      rom_rdata;
  wire [RAM_AW-1:0] ram_addr;
  wire              ram_read, ram_write;
  wire [31:0]       ram_wdata;
  wire [3:0]        ram_wstrb;
  logic [31:0]      ram_rdata;

  wire [31:0] HADDR, HWDATA;
  wire [2:0]  HBURST, HSIZE;
  wire        HMASTLOCK, HWRITE;
  wire [3:0]  HPROT;
  wire [1:0]  HTRANS;
  wire        jtag_tdo;

  cpu_ss #(
    .ROM_ADDR_WIDTH (ROM_AW),
    .RAM_ADDR_WIDTH (RAM_AW),
    .NUM_IRQ        (6)
  ) dut (
    .HCLK, .HRESETn,
    .rom_addr, .rom_read, .rom_rdata,
    .ram_addr, .ram_read, .ram_write, .ram_wdata, .ram_wstrb, .ram_rdata,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADY, .HRESP,
    .jtag_tck, .jtag_tms, .jtag_tdi, .jtag_tdo,
    .irq
  );

  // The CPU's bus, inside cpu_ss.
  wire [31:0] c_haddr  = dut.c_haddr;
  wire [1:0]  c_htrans = dut.c_htrans;
  wire        c_hwrite = dut.c_hwrite;
  wire [2:0]  c_hsize  = dut.c_hsize;
  wire [31:0] c_hwdata = dut.c_hwdata;
  wire        c_hready = dut.c_hready;
  wire        c_hresp  = dut.c_hresp;
  wire [31:0] c_hrdata = dut.c_hrdata;
  wire        rst_n_cpu = dut.rst_n_cpu;

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;
  always @(*) if (!init_done) assume (!HRESETn);

`ifdef FV_NO_DM_RESET
  always @(*) assume (!dut.sys_reset_req && !dut.hart_reset_req && !dut.dmihardreset_req);
`endif
`ifdef FV_NO_BS_INFLIGHT
  // The CPU starts nothing while a bank-switch write is in its data phase or
  // the reset it triggers is pending, so that reset cuts no transfer off.
  always @(*) if (rst_n_cpu && ((dut.dph_bs && dut.dph_write) || dut.bank_reset_req))
    assume (!c_htrans[1]);
`endif

  // Hazard3 issues single transfers only (hazard3_cpu_1port.v: hburst = 0).
  always @(*) assume (dut.c_hburst == 3'b000);

  // CPU port: cpu_ss is the subordinate. The manager is held to AHB-Lite
  // from the CPU's own reset, which is when Hazard3's bus restarts.
  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b1),
    .ERRM_PropertyType (1),   // assume a legal CPU
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),   // prove cpu_ss's response
    .RECS_PropertyType (2),
    .AUXS_PropertyType (2)
  ) u_pc_cpu (
    .HCLK, .HRESETn(rst_n_cpu), .HCLKEN(1'b1), .HSELx(1'b1),
    .HADDR(c_haddr), .HTRANS(c_htrans), .HWRITE(c_hwrite), .HSIZE(c_hsize),
    .HBURST(dut.c_hburst), .HPROT(dut.c_hprot), .HMASTLOCK(dut.c_hmastlock),
    .HWDATA(c_hwdata), .HRDATA(c_hrdata),
    .HREADY(c_hready), .HREADYOUT(c_hready), .HRESP(c_hresp)
  );

  // Peripheral port: cpu_ss is the manager.
  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b1),
    .ERRM_PropertyType (0),   // prove
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (1),   // assume a legal peripheral bus
    .RECS_PropertyType (2),
    .AUXS_PropertyType (2)
  ) u_pc_per (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(1'b1),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY, .HREADYOUT(HREADY), .HRESP
  );

  // ---- Memory models ---------------------------------------------------------
  // rom_ss: rdata is registered on rom_read and holds otherwise.
  // ram_ss: one port; a read returns the word on the next cycle and rdata
  // holds until the next read; a write stores the strobed bytes.
  // One word of each is tracked; every other word reads back arbitrary data.

  logic [ROM_AW-1:0] rom_t_q;
  logic [31:0]       rom_t_data_q;
  logic [RAM_AW-1:0] ram_t_q;
  always @(posedge HCLK) begin
    rom_t_q <= rom_t;  rom_t_data_q <= rom_t_data;  ram_t_q <= ram_t;
  end
  always @(*) if (init_done)
    assume (rom_t == rom_t_q && rom_t_data == rom_t_data_q && ram_t == ram_t_q);

  logic [31:0] ram_t_data;
  logic [3:0]  ram_t_valid = 4'b0;       // byte has been written

  always @(posedge HCLK) begin
    if (rom_read) rom_rdata <= (rom_addr == rom_t) ? rom_t_data : rom_junk;
    if (ram_read) ram_rdata <= (ram_addr == ram_t) ? ram_t_data : ram_junk;
    if (ram_write && ram_addr == ram_t)
      for (int b = 0; b < 4; b++)
        if (ram_wstrb[b]) begin
          ram_t_data[8*b +: 8] <= ram_wdata[8*b +: 8];
          ram_t_valid[b]       <= 1'b1;
        end
  end

  // ---- Reference CPU-side data phase ------------------------------------------

  typedef enum logic [1:0] { K_ROM, K_RAM, K_BS, K_EXT } kind_t;

  logic  ref_bank;   // reference bank-switch register

  function automatic kind_t kind_of(input logic [31:0] a, input logic bank);
    if (a[31])                 return K_EXT;
    if (a[31:29] == 3'b011)    return K_BS;
    if (a[30] == bank)         return K_ROM;
    return K_RAM;
  endfunction

  function automatic logic [3:0] lanes(input logic [2:0] size, input logic [1:0] a);
    case (size)
      3'd0:    return 4'b0001 << a;
      3'd1:    return 4'b0011 << {a[1], 1'b0};
      default: return 4'b1111;
    endcase
  endfunction

  logic        r_valid;   // a NONSEQ/SEQ is in its data phase
  logic        r_write;
  logic [31:0] r_addr;
  logic [2:0]  r_size;
  kind_t       r_kind;

  always @(posedge HCLK) begin
    if (!rst_n_cpu) begin
      r_valid <= 1'b0;
    end else if (c_hready) begin
      r_valid <= c_htrans[1];
      r_write <= c_hwrite;
      r_addr  <= c_haddr;
      r_size  <= c_hsize;
      r_kind  <= kind_of(c_haddr, ref_bank);
    end
  end

  wire done = rst_n_cpu && r_valid && c_hready;   // data phase completes


  // What the CPU has written to the tracked RAM word, byte by byte.
  logic [31:0] cpu_t_data;
  logic [3:0]  cpu_t_valid = 4'b0;
  wire         r_is_ram_t = r_kind == K_RAM && r_addr[2 +: RAM_AW] == ram_t;

  always @(posedge HCLK) begin
    if (!HRESETn) ref_bank <= 1'b0;
    else if (done && r_write && r_kind == K_BS && r_addr == BANK_SWITCH_ADDR)
      ref_bank <= c_hwdata[0];

    if (done && r_write && r_is_ram_t)
      for (int b = 0; b < 4; b++)
        if (lanes(r_size, r_addr[1:0])[b]) begin
          cpu_t_data[8*b +: 8] <= c_hwdata[8*b +: 8];
          cpu_t_valid[b]       <= 1'b1;
        end
  end

  // Peripheral bus data phase, as the bus sees it.
  logic p_valid;
  always @(posedge HCLK)
    if (!HRESETn)    p_valid <= 1'b0;
    else if (HREADY) p_valid <= HTRANS[1];

  // ---- Properties ------------------------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin
    // The bank register follows the writes to 0x7fff_fffc.
    BANK_REG:         assert (dut.bank_switch == ref_bank);

    // ram_ss has one port.
    RAM_SINGLE_PORT:  assert (!(ram_read && ram_write));

    if (done && !r_write) begin
      // Reads return what the memory holds and what the CPU wrote.
      if (r_kind == K_ROM && r_addr[2 +: ROM_AW] == rom_t)
        ROM_READ_DATA: assert (c_hrdata == rom_t_data);
      if (r_kind == K_BS)
        BS_READ_DATA: assert (c_hrdata == {31'b0, ref_bank});
    end

    if (rst_n_cpu && r_valid && r_kind == K_EXT) begin
      // A peripheral transfer completes when, and as, the bus says.
      EXT_READY: assert (c_hready == HREADY);
      EXT_RESP:  assert (c_hresp  == HRESP);
      if (!r_write)
        EXT_RDATA: assert (c_hrdata == HRDATA);
    end else if (rst_n_cpu && r_valid) begin
      // Local transfers never see ERROR.
      LOCAL_OKAY: assert (!c_hresp);
    end

    // cpu_ss's own data-phase decode agrees with the harness's. True in
    // every reachable state; stated so that induction (cpu_ss_ind.sby) does
    // not start from a state where they disagree.
    if (rst_n_cpu && r_valid) begin
      INV_DPH_EXT: assert (dut.dph_ext == (r_kind == K_EXT));
      INV_DPH_ROM: assert (dut.dph_rom == (r_kind == K_ROM));
      INV_DPH_RAM: assert (dut.dph_ram == (r_kind == K_RAM));
      INV_DPH_BS:  assert (dut.dph_bs  == (r_kind == K_BS));
      INV_DPH_WR:  assert (dut.dph_write == r_write);
    end

    // HADDR, HWDATA, HWRITE and HSIZE pass straight through cpu_ss, so the
    // two protocol checkers' one-cycle histories of them agree, and a data
    // phase on the peripheral bus is one on the CPU bus too.
    if (u_pc_per.hist && u_pc_cpu.hist) begin
      INV_PC_ADDR:  assert (u_pc_per.p_addr  == u_pc_cpu.p_addr);
      INV_PC_WDATA: assert (u_pc_per.p_wdata == u_pc_cpu.p_wdata);
      INV_PC_WRITE: assert (u_pc_per.p_write == u_pc_cpu.p_write);
      INV_PC_SIZE:  assert (u_pc_per.p_size  == u_pc_cpu.p_size);
    end
    if (u_pc_per.dphase) begin
      INV_PC_DPHASE: assert (u_pc_cpu.dphase && u_pc_cpu.dphase_write == u_pc_per.dphase_write);
    end

    // A peripheral data phase is in flight only while the CPU is waiting on
    // it: nothing on the peripheral bus is abandoned or answered to no one.
    if (p_valid)
      EXT_OWNED: assert (rst_n_cpu && r_valid && r_kind == K_EXT);

    // Only peripheral addresses reach the peripheral bus.
    if (HTRANS[1])
      EXT_ONLY: assert (c_haddr[31]);

    // An address phase taken while a reset is pending goes nowhere, so the
    // CPU must be in reset before its data phase.
    if ($past(rst_n_cpu && c_hready && c_htrans[1] && dut.block_r))
      SWALLOWED_RESETS: assert (!rst_n_cpu);
  end

  // ---- Covers ------------------------------------------------------------------
  always @(posedge HCLK) if (init_done && HRESETn) begin
    // A RAM read straight after a RAM write: the wait state, then the data.
    COVER_COLLIDE_READ: cover (done && !r_write && r_is_ram_t && dut.read_wait == 1'b0 &&
                               $past(dut.read_wait) && cpu_t_valid == 4'hf);
    COVER_ROM_READ:     cover (done && !r_write && r_kind == K_ROM && r_addr[2 +: ROM_AW] == rom_t);
    COVER_BANK_SWITCH:  cover (dut.rst_go_r && ref_bank);
    COVER_EXT_WAIT:     cover (rst_n_cpu && r_valid && r_kind == K_EXT && !HREADY);
    COVER_EXT_ERROR:    cover (done && r_kind == K_EXT && c_hresp);
    COVER_BS_READ:      cover (done && !r_write && r_kind == K_BS && ref_bank);
  end

  // Each reset source arriving in each bus state, and the reset then being
  // applied (V-CPUSS-COV-001). Sources: 0 bank switch, 1 ndmreset, 2 hart
  // reset. States: 0 peripheral wait state, 1 first ERROR cycle, 2 RAM read
  // replay, 3 bus idle.
  wire [2:0] src = {dut.hart_reset_req, dut.sys_reset_req,
                    dut.bank_write || dut.bank_reset_req};
  wire [3:0] st  = {!r_valid && !p_valid && !dut.read_wait,
                    dut.read_wait,
                    p_valid && !HREADY && HRESP,
                    p_valid && !HREADY && !HRESP};
  for (genvar i = 0; i < 3; i++) begin : g_src
    for (genvar j = 0; j < 4; j++) begin : g_st
      logic seen = 1'b0;   // source i was active in state j
      always @(posedge HCLK)
        if (!HRESETn) seen <= 1'b0;
        else if (rst_n_cpu && src[i] && st[j]) seen <= 1'b1;
      // A bank switch can never coincide with a RAM read replay: the replay
      // needs a RAM data phase, the bank switch write is a bank-switch data
      // phase, and nothing is accepted after it. So that pair is asserted
      // unreachable rather than covered.
      if (i == 0 && j == 2) begin : g_never
        always @(posedge HCLK) if (init_done && HRESETn)
          BS_NOT_IN_REPLAY: assert (!seen);
      end else begin : g_cov
        always @(posedge HCLK) if (init_done && HRESETn)
          COVER_RST_IN_STATE: cover (seen && $fell(rst_n_cpu));
      end
    end
  end

  // Per byte of the tracked RAM word.
  for (genvar b = 0; b < 4; b++) begin : g_byte
    always @(posedge HCLK) if (init_done && HRESETn && cpu_t_valid[b]) begin
      // Every byte the CPU wrote reached the RAM...
      RAM_HOLDS_WRITE: assert (ram_t_valid[b] && ram_t_data[8*b +: 8] == cpu_t_data[8*b +: 8]);
      // ...and reads back.
      if (done && !r_write && r_is_ram_t)
        RAM_READ_DATA: assert (c_hrdata[8*b +: 8] == cpu_t_data[8*b +: 8]);
    end
  end

endmodule

`default_nettype wire
