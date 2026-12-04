// Formal harness for cpu_ss (hw/rtl/cpu_ss.sv)
//
// cpu_ss is the SoC's only AHB-Lite manager: picorv32's native memory
// interface (and the debug unit's, through the ownership mux) converted to
// AHB-Lite, plus the ROM/RAM/bank-switch decode. The real picorv32 and the
// real dbg_ctrl are inside; everything around them is free:
//
//   - rom_rdata / ram_rdata: any program and any data,
//   - HREADY / HRESP / HRDATA: any legal AHB-Lite subordinate (ahb_lite_pc
//     ERRS assumed, wait states bounded),
//   - the debug port: any command sequence, under the usual valid/ready rule
//     (`FV_NO_DEBUG ties it off),
//   - irq: any external interrupt.
//
// Checked, against a reference built from the requesters' own outputs
// (picorv32's look-ahead port and dbg_ctrl's bus request), not cpu_ss's mux:
//   - AHB-Lite manager rules (ahb_lite_pc, AHBLitePC_Master=1, ERRM proven);
//   - routing: every access goes to exactly the ROM, RAM, bank-switch
//     register or AHB target its address and the bank state select, with the
//     right word address, write strobes and write data;
//   - AHB address phase: address, direction and transfer size are the
//     requester's (size from picorv32's mem_la_wstrb for data accesses);
//   - transaction integrity: every AHB access the CPU or the debug unit sees
//     complete is a data phase that same requester put on the bus, and reads
//     return HRDATA; ROM, RAM and bank-switch reads return their own data;
//   - write data: HWDATA carries the store data of the owning requester;
//   - bank switch: it changes only when the requester writes 0x7fff_fffc,
//     to bit 0 of what was written;
//   - debug AHB accesses carry the address and size of the command the host
//     put on the debug port;
//   - bus-error IRQ (IRQ 2): raised exactly when an AHB transfer the CPU owns
//     completes with ERROR, once per transfer, and never for a debug-sourced
//     transfer (GRPR-DBG-017).
// Reset is asserted in the first cycle and may reassert at any later cycle.
//
// Bounded (bmc): picorv32 has too much state for k-induction without a large
// invariant set. Depth is set in cpu_ss.sby.

`default_nettype none

module cpu_ss_fv (
  input wire        HCLK,
  input wire        HRESETn,
  input wire [31:0] rom_rdata,
  input wire [31:0] ram_rdata,
  input wire [31:0] HRDATA,
  input wire        HREADY,
  input wire        HRESP,
  input wire        dbg_req_valid,
  input wire [3:0]  dbg_req_cmd,
  input wire [31:0] dbg_req_addr,
  input wire [31:0] dbg_req_wdata,
  input wire [1:0]  dbg_req_size,
  input wire        dbg_rsp_ready,
  input wire [1:0]  irq
);

  // ---- DUT -----------------------------------------------------------------

  wire [7:0]  rom_addr;
  wire        rom_read;
  wire [9:0]  ram_addr;
  wire        ram_read, ram_write;
  wire [31:0] ram_wdata;
  wire [3:0]  ram_wstrb;
  wire [31:0] HADDR, HWDATA;
  wire [2:0]  HBURST, HSIZE;
  wire        HMASTLOCK, HWRITE;
  wire [3:0]  HPROT;
  wire [1:0]  HTRANS;
  wire        dbg_req_ready, dbg_rsp_valid, dbg_rsp_err, dbg_lock_active;
  wire [31:0] dbg_rsp_rdata;
  wire        trace_valid;
  wire [35:0] trace_data;

  // NUM_IRQ as digital_ss instantiates it ({uart_rx_error_irq, uart_rx_irq}).
  cpu_ss #(.NUM_IRQ(2)) dut (
    .HCLK, .HRESETn,
    .rom_addr, .rom_read, .rom_rdata,
    .ram_addr, .ram_read, .ram_write, .ram_wdata, .ram_wstrb, .ram_rdata,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADY, .HRESP,
    .dbg_req_valid, .dbg_req_ready, .dbg_req_cmd, .dbg_req_addr,
    .dbg_req_wdata, .dbg_req_size,
    .dbg_rsp_valid, .dbg_rsp_ready, .dbg_rsp_rdata, .dbg_rsp_err,
    .dbg_lock_active,
    .irq(irq),
    .trace_valid, .trace_data
  );

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;

  always @(*) begin
    // Reset in the first cycle; after that it may reassert at any time.
    if (!init_done) assume (!HRESETn);
`ifdef FV_NO_DEBUG
    assume (!dbg_req_valid);
`endif
`ifdef FV_NO_AHB_FETCH
    // Firmware runs from ROM/RAM; nothing in the AHB aperture is executable.
    // Without this, picorv32's instruction prefetch look-ahead (which can
    // repeat, and can be asserted for a word it then takes from its prefetch
    // buffer) reaches the bus - see the cpu_fetch task.
    assume (!(dut.cpu_la_read && dut.cpu_la_addr[31] &&
              (dut.u_cpu.mem_do_rinst || dut.u_cpu.mem_do_prefetch)));
`endif
  end

  // Debug port: a request is held, unchanged, until it is accepted.
  logic       p_req_pending;
  logic [3:0] p_cmd;
  logic [31:0] p_addr, p_wdata;
  logic [1:0] p_size;
  always @(posedge HCLK) begin
    p_req_pending <= HRESETn && dbg_req_valid && !dbg_req_ready;
    p_cmd <= dbg_req_cmd; p_addr <= dbg_req_addr;
    p_wdata <= dbg_req_wdata; p_size <= dbg_req_size;
  end
  always @(*) if (init_done && p_req_pending)
    assume (dbg_req_valid && dbg_req_cmd == p_cmd && dbg_req_addr == p_addr &&
            dbg_req_wdata == p_wdata && dbg_req_size == p_size);

  // AHB-Lite: cpu_ss is the manager. Its signals are proven, the
  // subordinate's response is assumed legal with bounded wait states.
  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b1),
    .ERRM_PropertyType (0),
    .RECM_PropertyType (0),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (1),
    .RECS_PropertyType (1),
    .AUXS_PropertyType (2),
    .MAX_WAIT_STATES   (3)
  ) u_pc (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(1'b1),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY, .HREADYOUT(HREADY), .HRESP
  );

  // ---- Requester-side reference -----------------------------------------------
  //
  // Everything here is built from what the two requesters themselves drive -
  // picorv32's look-ahead outputs and dbg_ctrl's bus-request outputs - not
  // from cpu_ss's ownership mux, so a wrong mux select cannot hide itself.
  // The debug unit is the requester exactly when dbg_ctrl owns the bus
  // (dbg_own) and is asking for a transfer (dbg_req).

  wire        owner_dbg = dut.u_dbg_ctrl.dbg_own && dut.u_dbg_ctrl.dbg_req;

  wire        cpu_read  = dut.u_cpu.mem_la_read;
  wire        cpu_write = dut.u_cpu.mem_la_write;
  wire [31:0] cpu_addr  = dut.u_cpu.mem_la_addr;
  wire        cpu_fetch = dut.u_cpu.mem_do_rinst || dut.u_cpu.mem_do_prefetch;

  wire        req_read  = owner_dbg ? !dut.u_dbg_ctrl.dbg_write : cpu_read;
  wire        req_write = owner_dbg ?  dut.u_dbg_ctrl.dbg_write : cpu_write;
  wire [31:0] req_addr  = owner_dbg ?  dut.u_dbg_ctrl.dbg_addr  : cpu_addr;
  wire [31:0] req_wdata = owner_dbg ?  dut.u_dbg_ctrl.dbg_wdata : dut.u_cpu.mem_la_wdata;
  wire [3:0]  req_wstrb = owner_dbg ?  dut.u_dbg_ctrl.dbg_wstrb : dut.u_cpu.mem_la_wstrb;
  wire        req_any   = req_read || req_write;

  // The debug host's command, as it crossed the debug port. dbg_ctrl holds
  // one command at a time, so this is the command any debug transfer serves.
  logic [31:0] host_addr;
  logic [1:0]  host_size;
  always @(posedge HCLK)
    if (dbg_req_valid && dbg_req_ready) begin
      host_addr <= dbg_req_addr;
      host_size <= dbg_req_size;
    end
  wire host_aligned = host_size == 2'd0 ||
                      (host_size == 2'd1 && !host_addr[0]) ||
                      (host_size == 2'd2 && host_addr[1:0] == 2'b00);

  // ---- Bank switch reference -------------------------------------------------
  //
  // sw/boot/bootloader.c and sw/src/config.h: a write of bit 0 to 0x7fff_fffc
  // swaps the banks. Bank 0 (reset): ROM at 0x0000_0000, RAM at 0x4000_0000.
  // Bank 1: RAM at 0x0000_0000, ROM at 0x4000_0000. 0x6000_0000-0x7fff_ffff is
  // the bank-switch register; 0x8000_0000 and up is AHB. The new value is
  // visible two edges after the requester's look-ahead write (look-ahead,
  // then the registered stage), unless the debug unit holds the CPU in reset.

  logic ref_bank, bs_pending, bs_data;

  always @(posedge HCLK) begin
    if (!HRESETn) begin
      ref_bank   <= 1'b0;
      bs_pending <= 1'b0;
    end else begin
      bs_pending <= req_write && req_addr == 32'h7fff_fffc && req_wstrb[0] &&
                    !dut.cpu_rst_req;
      bs_data    <= req_wdata[0];
      if (bs_pending && !dut.cpu_rst_req) ref_bank <= bs_data;
    end
  end

  // Where the requester's address goes.
  wire [2:0] rgn     = req_addr[31:29];
  wire       exp_rom = ((rgn == 3'b000 || rgn == 3'b001) && !ref_bank) ||
                       ( rgn == 3'b010                   &&  ref_bank);
  wire       exp_ram = ((rgn == 3'b000 || rgn == 3'b001) &&  ref_bank) ||
                       ( rgn == 3'b010                   && !ref_bank);
  wire       exp_bs  =   rgn == 3'b011;
  wire       exp_ahb =   rgn[2];

  // ---- AHB data-phase reference ----------------------------------------------

  logic        dp_valid, dp_dbg, dp_write;
  logic [31:0] dp_addr, dp_wdata;
  logic [3:0]  dp_lanes;

  function automatic logic [3:0] lanes(input logic [1:0] a, input logic [2:0] s);
    case (s)
      3'd0:    return 4'b0001 << a;
      3'd1:    return a[1] ? 4'b1100 : 4'b0011;
      default: return 4'b1111;
    endcase
  endfunction

  function automatic logic [31:0] lane_bits(input logic [3:0] l);
    return {{8{l[3]}}, {8{l[2]}}, {8{l[1]}}, {8{l[0]}}};
  endfunction

  always @(posedge HCLK) begin
    if (!HRESETn) begin
      dp_valid <= 1'b0;
    end else if (HREADY) begin
      // The accepted address phase becomes the data phase, owned by whoever
      // requested it.
      dp_valid <= HTRANS == 2'b10;
      dp_dbg   <= owner_dbg;
      dp_write <= HWRITE;
      dp_addr  <= HADDR;
      dp_lanes <= lanes(HADDR[1:0], HSIZE);
      dp_wdata <= req_wdata;
    end
  end

`ifdef FV_DBG_NO_OVERLAP
  // Diagnostic only: the debug unit never starts a transfer while an AHB data
  // phase is outstanding. Separates finding 4 (completion handed to the
  // wrong requester) from anything else in the debug path.
  always @(*) if (init_done && HRESETn)
    assume (!(owner_dbg && (dp_valid || dut.ahb_sel_r || dut.mem_valid)));
`endif

  // ---- CPU ROM/RAM/bank-switch read reference ----------------------------------

  // Where the CPU's outstanding access went, recorded at its look-ahead.
  localparam logic [1:0] SRC_ROM = 2'd0, SRC_RAM = 2'd1, SRC_BS = 2'd2, SRC_AHB = 2'd3;
  logic [1:0] cpu_src;
  always @(posedge HCLK)
    if ((cpu_read || cpu_write) && !owner_dbg)
      cpu_src <= exp_rom ? SRC_ROM : exp_ram ? SRC_RAM : exp_bs ? SRC_BS : SRC_AHB;

  // ---- Completions -------------------------------------------------------------

  wire cpu_ahb_wait  = dut.u_cpu.mem_valid && dut.u_cpu.mem_addr[31];
  wire cpu_completes = dut.u_cpu.mem_valid && dut.u_cpu.mem_ready;
  // dbg_ready is high whenever the debug unit owns the bus and nothing is
  // outstanding; dbg_ctrl only acts on it while it is requesting a transfer.
  wire dbg_completes = dut.u_dbg_ctrl.dbg_ready && owner_dbg;

  // ---- Properties ------------------------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin

    // -- Routing: each requester access goes to exactly the target the address
    //    and bank select, and nowhere else.
    ROUTE_AHB: assert ((HTRANS == 2'b10) == (req_any && exp_ahb));
    ROUTE_ROM: assert (dut.rom_read  == (req_read  && exp_rom));
    ROUTE_RAM: assert (dut.ram_read  == (req_read  && exp_ram) &&
                       dut.ram_write == (req_write && exp_ram));
    if (dut.rom_read)
      ROM_ADDR: assert (dut.rom_addr == req_addr[9:2]);
    if (dut.ram_read || dut.ram_write)
      RAM_ADDR: assert (dut.ram_addr == req_addr[11:2]);
    if (dut.ram_write)
      RAM_WRITE: assert (dut.ram_wstrb == req_wstrb &&
                         ((dut.ram_wdata ^ req_wdata) & lane_bits(req_wstrb)) == '0);

    // -- AHB address phase: address, direction and size are the requester's.
    if (HTRANS == 2'b10) begin
      AHB_ADDR:  assert (HADDR[31:2] == req_addr[31:2] && HWRITE == req_write);
      // picorv32 drives mem_la_wstrb from the access size and byte address
      // for loads as well as stores; instruction fetches carry no size.
      if (!owner_dbg && !cpu_fetch)
        AHB_SIZE: assert (lanes(HADDR[1:0], HSIZE) == req_wstrb);
      // A debug access is the host's command: byte address and size
      // included. (Misaligned and size-3 commands are out of contract.)
      if (owner_dbg && host_aligned)
        DBG_AHB_ADDR_SIZE: assert (HADDR == host_addr && HSIZE == {1'b0, host_size});
    end

    // -- The CPU only sees an AHB access complete when a data phase it owns
    //    completes, at its address; reads return HRDATA.
    if (cpu_completes && cpu_ahb_wait) begin
      CPU_COMPLETION_OWNED: assert (dp_valid && !dp_dbg && HREADY &&
                                    dp_addr[31:2] == dut.u_cpu.mem_addr[31:2]);
      if (dut.u_cpu.mem_wstrb == 4'b0000)
        CPU_READ_DATA:      assert (dut.u_cpu.mem_rdata == HRDATA);
    end

    // -- ROM, RAM and the bank-switch register return their own data.
    if (cpu_completes && !cpu_ahb_wait && dut.u_cpu.mem_wstrb == 4'b0000) begin
      if (cpu_src == SRC_ROM) CPU_ROM_DATA: assert (dut.u_cpu.mem_rdata == dut.rom_rdata);
      if (cpu_src == SRC_RAM) CPU_RAM_DATA: assert (dut.u_cpu.mem_rdata == dut.ram_rdata);
      if (cpu_src == SRC_BS)  CPU_BS_DATA:  assert (dut.u_cpu.mem_rdata == {31'b0, ref_bank});
    end

    // -- The debug unit only sees an AHB access complete when a data phase it
    //    owns completes.
    if (dbg_completes && dut.u_dbg_ctrl.dbg_addr[31]) begin
      DBG_COMPLETION_OWNED: assert (dp_valid && dp_dbg && HREADY &&
                                    dp_addr[31:2] == dut.u_dbg_ctrl.dbg_addr[31:2]);
      if (!dut.u_dbg_ctrl.dbg_write)
        DBG_READ_DATA:      assert (dut.u_dbg_ctrl.dbg_rdata == HRDATA);
    end

    // -- Write data on the bus is the owning requester's store data.
    if (dp_valid && dp_write)
      AHB_WRITE_DATA: assert (((HWDATA ^ dp_wdata) & lane_bits(dp_lanes)) == '0);

    // -- Bank switch.
    BANK_SWITCH: assert (dut.bank_switch == ref_bank);

    // -- Bus-error IRQ: the CPU's IRQ 2 is exactly "an AHB data phase the
    //    CPU owns completes with ERROR" (the completing, HREADY-high cycle of
    //    the two-cycle response, so one pulse per failed transfer). A
    //    debug-sourced error must not raise it (GRPR-DBG-017).
    BUS_ERROR_IRQ: assert (dut.irq_int[2] == (dp_valid && !dp_dbg && HREADY && HRESP));
    // GRPR-DBG-017 on its own: no IRQ 2 on the completing cycle of a data
    // phase the debug unit issued. Keyed on the data phase's owner (dp_dbg),
    // not on owner_dbg: finding 3 lets the debug unit drop its request in
    // the address phase, so owner_dbg is already low when the ERROR arrives.
    DBG_ERROR_NO_IRQ: assert (!(dut.irq_int[2] && dp_valid && dp_dbg));
  end

  // ---- Reachability -----------------------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin
    COVER_CPU_AHB_READ:  cover (cpu_completes && cpu_ahb_wait && dut.u_cpu.mem_wstrb == 0);
    COVER_CPU_AHB_WRITE: cover (cpu_completes && cpu_ahb_wait && dut.u_cpu.mem_wstrb != 0);
    COVER_CPU_RAM_READ:  cover (cpu_completes && cpu_src == SRC_RAM && dut.u_cpu.mem_wstrb == 0);
    COVER_BANK_SWITCH:   cover (dut.bank_switch);
    COVER_BUS_ERROR_IRQ: cover (dut.irq_int[2] && dp_valid && !dp_dbg);
    COVER_RAM_AFTER_SWITCH: cover (ref_bank && dut.ram_read && req_addr[31:29] == 3'b000);
`ifndef FV_NO_DEBUG
    // A debug-issued AHB data phase completing, judged on the bus rather than
    // on dbg_ready (which finding 3 raises in the address phase).
    COVER_DBG_AHB:       cover (dp_valid && dp_dbg && HREADY);
    COVER_DBG_AHB_ERROR: cover (dp_valid && dp_dbg && HREADY && HRESP);
    // A STEP / RESUME the debug unit actually carries out (accepted, CPU
    // halted, debug enabled) - not merely one its handshake accepted.
    COVER_DBG_STEP:      cover (dut.u_dbg_ctrl.req_pending_r && dut.u_dbg_ctrl.req_cmd_r == 4'h7 &&
                                !dut.u_dbg_ctrl.refuse);
    COVER_DBG_RESUME:    cover (dut.u_dbg_ctrl.req_pending_r && dut.u_dbg_ctrl.req_cmd_r == 4'h8 &&
                                !dut.u_dbg_ctrl.refuse);
`endif
  end

endmodule

`default_nettype wire
