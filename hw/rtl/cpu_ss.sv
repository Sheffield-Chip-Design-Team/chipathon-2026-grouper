// CPU subsystem: Hazard3 (RV32EMC) with a RISC-V debug module and JTAG DTM.
//
// Hazard3 has a single AHB5 port. This block decodes it on haddr[31:29], as the
// previous picorv32 subsystem did:
//
//                 bank 0   bank 1
//   0x0000_0000   ROM      RAM
//   0x4000_0000   RAM      ROM
//   0x6000_0000   bank switch register (write 0x7fff_fffc: set bank, reset CPU)
//   0x8000_0000+  peripheral AHB
//
// ROM and RAM are synchronous: address in the AHB address phase, data in the
// data phase. The SRAM has one port, so a RAM read that follows a RAM write
// takes one wait state.

module cpu_ss
  import ahb3lite_pkg::*;
#(
  parameter int ADDR_WIDTH = 32,
  parameter int DATA_WIDTH = 32,
  parameter int ROM_ADDR_WIDTH = 8,
  parameter int RAM_ADDR_WIDTH = 11,
  parameter int NUM_IRQ = 2
) (
  input  logic                      HCLK,
  input  logic                      HRESETn,

  // ROM Interface
  output logic [ROM_ADDR_WIDTH-1:0] rom_addr,
  output logic                      rom_read,
  input  logic [31:0]               rom_rdata,

  // RAM Interface
  output logic [RAM_ADDR_WIDTH-1:0] ram_addr,
  output logic                      ram_read,
  output logic                      ram_write,
  output logic [31:0]               ram_wdata,
  output logic [3:0]                ram_wstrb,
  input  logic [31:0]               ram_rdata,

  // Peripheral AHB-Lite master
  output logic [ADDR_WIDTH-1:0]     HADDR,
  output logic [2:0]                HBURST,
  output logic                      HMASTLOCK,
  output logic [3:0]                HPROT,
  output logic [2:0]                HSIZE,
  output logic [1:0]                HTRANS,
  output logic [DATA_WIDTH-1:0]     HWDATA,
  output logic                      HWRITE,
  input  logic [DATA_WIDTH-1:0]     HRDATA,
  input  logic                      HREADY,
  input  logic                      HRESP,

  // JTAG
  input  logic                      jtag_tck,
  input  logic                      jtag_tms,
  input  logic                      jtag_tdi,
  output logic                      jtag_tdo,

  input  logic [NUM_IRQ-1:0]        irq
);

  localparam logic [31:0] BANK_SWITCH_ADDR = 32'h7fff_fffc;

  // --- CPU bus ---------------------------------------------------------------
  logic [31:0] c_haddr, c_hwdata, c_hrdata;
  logic [1:0]  c_htrans;
  logic [2:0]  c_hsize, c_hburst;
  logic [3:0]  c_hprot;
  logic        c_hwrite, c_hmastlock, c_hready, c_hresp;

  // --- Debug module <-> hart ---------------------------------------------------
  logic        sys_reset_req, hart_reset_req;
  logic        hart_req_halt, hart_req_halt_on_reset, hart_req_resume;
  logic        hart_halted, hart_running;
  logic [31:0] data0_to_hart, data0_from_hart, instr_data;
  logic        data0_wen, instr_vld, instr_rdy, caught_exception, caught_ebreak;
  logic [31:0] sbus_addr, sbus_wdata, sbus_rdata;
  logic [1:0]  sbus_size;
  logic        sbus_write, sbus_vld, sbus_rdy, sbus_err;

  // --- Resets ------------------------------------------------------------------
  // Three things reset the CPU without resetting the bus: ndmreset, a debug
  // hart reset, and a bank switch. The peripherals keep running across that
  // reset, so it must not land in the middle of a transfer (#44): the
  // transfer's data phase would lose its owner, HWDATA would collapse to the
  // CPU's reset value, and the restarted CPU could issue its first address
  // phase into the old transfer's wait states.
  //
  // So a request is held off until the bus is idle:
  //   1. at the next transfer boundary block_r sets. From then on no address
  //      phase is taken: HTRANS to the peripherals is held IDLE and nothing
  //      is recorded as a data phase or sent to the ROM or RAM;
  //   2. the data phase already in flight runs to completion as normal, and
  //      the CPU sees its result;
  //   3. on the edge where it completes, rst_go_r asserts the reset.
  // The address phase the CPU presents in that last cycle looks accepted to
  // the CPU (HREADY is high), but it goes nowhere: the CPU is in reset before
  // its data phase. Once block_r is set the reset always follows, even if the
  // request goes away first, because that address phase has been swallowed.
  //
  // c_hready is never held low for this. A pending reset must not stall an
  // IDLE data phase or hold HREADY low while the CPU is in reset (AHB-Lite
  // 3.2, 7.1.2); the first fix of #44 did both.
  //
  // block_r only changes on a cycle whose data phase completes. A NONSEQ that
  // the CPU has already put on the bus during a wait state must stay there
  // until it is accepted (AHB-Lite 3.6.2), so a request arriving mid-wait
  // lets that one transfer through and blocks the one after it.
  logic bank_write;     // the bank switch store is in its data phase
  logic bank_reset_req; // bank switch written, CPU reset not yet applied
  logic rst_req;        // some source wants the CPU in reset
  logic block_r;        // no new transfers: a reset is waiting for the bus
  logic dph_done;       // the current data phase completes this cycle
  logic rst_go_r;       // reset applied
  logic rst_n_cpu;

  // bank_write counts from its own data phase, so the bank switch store
  // blocks the transfer after it rather than the one after that.
  assign rst_req = sys_reset_req || hart_reset_req || bank_reset_req || bank_write;

  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (!HRESETn) rst_go_r <= 1'b0;
    else          rst_go_r <= block_r && dph_done;
  end

  hazard3_reset_sync u_cpu_rst_sync (
    .clk       (HCLK),
    .rst_n_in  (HRESETn && !rst_go_r),
    .rst_n_out (rst_n_cpu)
  );

  // --- CPU ----------------------------------------------------------------------
  logic pwrup_req;

  hazard3_cpu_1port #(
    .EXTENSION_A         (0),
    .EXTENSION_C         (1),
    .EXTENSION_E         (1),
    .EXTENSION_M         (1),
    .CSR_COUNTER         (1),
    .EXTENSION_XH3IRQ    (1),   // per-source enables (meiea CSR)
    .DEBUG_SUPPORT       (1),
    .BREAKPOINT_TRIGGERS (2),
    .NUM_IRQS            (NUM_IRQ)
  ) u_cpu (
    .clk                        (HCLK),
    .clk_always_on              (HCLK),
    .rst_n                      (rst_n_cpu),
    .pwrup_req                  (pwrup_req),
    .pwrup_ack                  (pwrup_req),
    .clk_en                     (),
    .unblock_out                (),
    .unblock_in                 (1'b0),
    .haddr                      (c_haddr),
    .hwrite                     (c_hwrite),
    .htrans                     (c_htrans),
    .hsize                      (c_hsize),
    .hburst                     (c_hburst),
    .hprot                      (c_hprot),
    .hmastlock                  (c_hmastlock),
    .hmaster                    (),
    .hexcl                      (),
    .hready                     (c_hready),
    .hresp                      (c_hresp),
    .hexokay                    (1'b1),
    .hwdata                     (c_hwdata),
    .hrdata                     (c_hrdata),
    .fence_i_vld                (),
    .fence_d_vld                (),
    .fence_rdy                  (1'b1),
    .dbg_req_halt               (hart_req_halt),
    .dbg_req_halt_on_reset      (hart_req_halt_on_reset),
    .dbg_req_resume             (hart_req_resume),
    .dbg_halted                 (hart_halted),
    .dbg_running                (hart_running),
    .dbg_data0_rdata            (data0_to_hart),
    .dbg_data0_wdata            (data0_from_hart),
    .dbg_data0_wen              (data0_wen),
    .dbg_instr_data             (instr_data),
    .dbg_instr_data_vld         (instr_vld),
    .dbg_instr_data_rdy         (instr_rdy),
    .dbg_instr_caught_exception (caught_exception),
    .dbg_instr_caught_ebreak    (caught_ebreak),
    .dbg_sbus_addr              (sbus_addr),
    .dbg_sbus_write             (sbus_write),
    .dbg_sbus_size              (sbus_size),
    .dbg_sbus_vld               (sbus_vld),
    .dbg_sbus_rdy               (sbus_rdy),
    .dbg_sbus_err               (sbus_err),
    .dbg_sbus_wdata             (sbus_wdata),
    .dbg_sbus_rdata             (sbus_rdata),
    .mhartid_val                (32'h0),
    .eco_version                (4'h0),
    .irq                        (irq),
    .soft_irq                   (1'b0),
    .timer_irq                  (1'b0)
  );

  // --- JTAG DTM and debug module -----------------------------------------------
  logic        dmi_psel, dmi_penable, dmi_pwrite, dmi_pready, dmi_pslverr;
  logic [8:0]  dmi_paddr;
  logic [31:0] dmi_pwdata, dmi_prdata;
  logic        dmihardreset_req, rst_n_dmi;

  hazard3_reset_sync u_dmi_rst_sync (
    .clk       (HCLK),
    .rst_n_in  (HRESETn && !dmihardreset_req),
    .rst_n_out (rst_n_dmi)
  );

  // IDCODE: bit 0 must be 1 (IEEE 1149.1); OpenOCD's -expected-id must match.
  localparam logic [31:0] JTAG_IDCODE = 32'h0000_0067;

`ifdef FPGA_BSCAN_DTM
  // FPGA only (fpga/grouper_nexys4ddr.core): the DTM's two registers are hung off
  // the Xilinx chip TAP (BSCANE2 USER3 = DTMCS, USER4 = DMI), so OpenOCD debugs
  // the core over the same USB-JTAG that programs the FPGA. The jtag_* pins are
  // unused and TDO is held low.
  hazard3_xilinx7_jtag_dtm #(
    .SEL_DTMCS (3),
    .SEL_DMI   (4)
  ) u_dtm (
    .dmihardreset_req (dmihardreset_req),
    .clk_dmi          (HCLK),
    .rst_n_dmi        (rst_n_dmi),
    .dmi_psel         (dmi_psel),
    .dmi_penable      (dmi_penable),
    .dmi_pwrite       (dmi_pwrite),
    .dmi_paddr        (dmi_paddr),
    .dmi_pwdata       (dmi_pwdata),
    .dmi_prdata       (dmi_prdata),
    .dmi_pready       (dmi_pready),
    .dmi_pslverr      (dmi_pslverr)
  );
  assign jtag_tdo = 1'b0;
`else
  hazard3_jtag_dtm #(
    .IDCODE (JTAG_IDCODE)
  ) u_dtm (
    .tck              (jtag_tck),
    .trst_n           (HRESETn),
    .tms              (jtag_tms),
    .tdi              (jtag_tdi),
    .tdo              (jtag_tdo),
    .dmihardreset_req (dmihardreset_req),
    .clk_dmi          (HCLK),
    .rst_n_dmi        (rst_n_dmi),
    .dmi_psel         (dmi_psel),
    .dmi_penable      (dmi_penable),
    .dmi_pwrite       (dmi_pwrite),
    .dmi_paddr        (dmi_paddr),
    .dmi_pwdata       (dmi_pwdata),
    .dmi_prdata       (dmi_prdata),
    .dmi_pready       (dmi_pready),
    .dmi_pslverr      (dmi_pslverr)
  );
`endif

  hazard3_dm #(
    .N_HARTS  (1),
    .HAVE_SBA (1)
  ) u_dm (
    .clk                         (HCLK),
    .rst_n                       (HRESETn),
    .dmi_psel                    (dmi_psel),
    .dmi_penable                 (dmi_penable),
    .dmi_pwrite                  (dmi_pwrite),
    .dmi_paddr                   (dmi_paddr),
    .dmi_pwdata                  (dmi_pwdata),
    .dmi_prdata                  (dmi_prdata),
    .dmi_pready                  (dmi_pready),
    .dmi_pslverr                 (dmi_pslverr),
    .sys_reset_req               (sys_reset_req),
    .sys_reset_done              (rst_n_cpu),
    .hart_reset_req              (hart_reset_req),
    .hart_reset_done             (rst_n_cpu),
    .hart_req_halt               (hart_req_halt),
    .hart_req_halt_on_reset      (hart_req_halt_on_reset),
    .hart_req_resume             (hart_req_resume),
    .hart_halted                 (hart_halted),
    .hart_running                (hart_running),
    .hart_data0_rdata            (data0_to_hart),
    .hart_data0_wdata            (data0_from_hart),
    .hart_data0_wen              (data0_wen),
    .hart_instr_data             (instr_data),
    .hart_instr_data_vld         (instr_vld),
    .hart_instr_data_rdy         (instr_rdy),
    .hart_instr_caught_exception (caught_exception),
    .hart_instr_caught_ebreak    (caught_ebreak),
    .sbus_addr                   (sbus_addr),
    .sbus_write                  (sbus_write),
    .sbus_size                   (sbus_size),
    .sbus_vld                    (sbus_vld),
    .sbus_rdy                    (sbus_rdy),
    .sbus_err                    (sbus_err),
    .sbus_wdata                  (sbus_wdata),
    .sbus_rdata                  (sbus_rdata)
  );

  // --- Address decode ------------------------------------------------------------
  logic bank_switch;
  logic sel_ext, sel_bs, sel_low, sel_rom, sel_ram;

  assign sel_ext = c_haddr[31];
  assign sel_bs  = c_haddr[31:29] == 3'b011;
  assign sel_low = !c_haddr[31] && !sel_bs;
  assign sel_rom = sel_low && (c_haddr[30] == bank_switch);
  assign sel_ram = sel_low && (c_haddr[30] != bank_switch);

  // Data phase state
  logic        dph_ext, dph_rom, dph_ram, dph_bs, dph_write;
  logic        read_wait;       // first cycle of a RAM read that collided with a write
  logic [31:0] dph_addr;
  logic [3:0]  dph_wstrb;

  logic accept;                 // this cycle's address phase is taken
  logic collide;

  assign dph_done = dph_ext ? HREADY : !read_wait;
  assign c_hready = dph_done;
  assign c_hresp  = dph_ext && HRESP;

  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (!HRESETn)      block_r <= 1'b0;
    else if (dph_done) block_r <= rst_req;
  end
  assign accept   = c_hready && c_htrans[1] && !block_r;
  assign collide  = accept && sel_ram && !c_hwrite && dph_ram && dph_write;

  always_ff @(posedge HCLK, negedge rst_n_cpu) begin
    if (!rst_n_cpu) begin
      dph_ext   <= 1'b0;
      dph_rom   <= 1'b0;
      dph_ram   <= 1'b0;
      dph_bs    <= 1'b0;
      dph_write <= 1'b0;
      read_wait <= 1'b0;
      dph_addr  <= '0;
      dph_wstrb <= '0;
    end else begin
      read_wait <= collide;
      if (dph_done) begin
        dph_ext   <= accept && sel_ext;
        dph_rom   <= accept && sel_rom;
        dph_ram   <= accept && sel_ram;
        dph_bs    <= accept && sel_bs;
        dph_write <= accept && c_hwrite;
        if (accept) begin
          dph_addr  <= c_haddr;
          dph_wstrb <= generate_byte_select_32(c_hsize, c_haddr[1:0]);
        end
      end
    end
  end

  // ROM
  assign rom_read = accept && sel_rom && !c_hwrite;
  assign rom_addr = c_haddr[2 +: ROM_ADDR_WIDTH];

  // RAM: a write uses the port in its data phase; a read that collides with
  // one is replayed from dph_addr in the following cycle.
  assign ram_write = dph_ram && dph_write;
  assign ram_read  = (accept && sel_ram && !c_hwrite && !collide) || read_wait;
  assign ram_addr  = (ram_write || read_wait) ? dph_addr[2 +: RAM_ADDR_WIDTH]
                                              : c_haddr[2 +: RAM_ADDR_WIDTH];
  assign ram_wdata = c_hwdata;
  assign ram_wstrb = dph_wstrb;

  // Bank switch register. Kept over the CPU reset it causes, which is
  // requested here and applied once the bus is idle (see Resets above).
  assign bank_write = dph_bs && dph_write && (dph_addr == BANK_SWITCH_ADDR);

  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (!HRESETn) begin
      bank_switch    <= 1'b0;
      bank_reset_req <= 1'b0;
    end else begin
      if (bank_write)    bank_reset_req <= 1'b1;
      else if (rst_go_r) bank_reset_req <= 1'b0;
      if (bank_write) bank_switch <= c_hwdata[0];
    end
  end

  assign c_hrdata = dph_ext ? HRDATA
                  : dph_rom ? rom_rdata
                  : dph_ram ? ram_rdata
                  : dph_bs  ? {31'b0, bank_switch}
                  : 32'h0;

  // Peripheral bus. Held IDLE while a local read is stalling or a reset is
  // waiting for the bus, so the interconnect never accepts an address phase
  // the CPU has not completed.
  assign HADDR     = c_haddr;
  assign HBURST    = c_hburst;
  assign HMASTLOCK = c_hmastlock;
  assign HPROT     = c_hprot;
  assign HSIZE     = c_hsize;
  assign HTRANS    = (sel_ext && !read_wait && !block_r) ? c_htrans : 2'b00;
  assign HWDATA    = c_hwdata;
  assign HWRITE    = c_hwrite;

endmodule
