// AHB-Lite QSPI peripheral
//
// Register map:
//   0x00 CTRL
//   0x04 CMD
//   0x08 STATUS
//   0x0C ADDR
//   0x10 DATA
//   0x14 MEMCFG   memory-window target and read dummy cycles
//
// CMD supplies an arbitrary opcode. DIR controls only the DATA phase direction
//
// Error model:
//   - An access the block cannot perform gets the two-cycle AHB ERROR: a
//     malformed register access, and a memory-window access that is
//     misaligned, writes the NOR, is past the NOR, or that CTRL/MEMCFG does
//     not allow (see MEM_START). Window errors also set a STATUS flag.
//   - A refused START is answered OKAY: it sets CFG_ERR, WRITE_BLOCKED or
//     ADDR_ERR, raises the error interrupt if enabled, and leaves CMD unchanged.
//
// tCEM: the APS6404L may hold CE# low for at most tCEM = 8 us (80 HCLK at
// 10 MHz) so that it can refresh. So every PSRAM command runs at CLKDIV 0,
// and one with an address or data phase also has to be QPI with at most
// PSRAM_MAX_DUMMY wait cycles; anything else is refused. A single-bit 32-bit
// read would be 64 SCK (12.8 us at CLKDIV 0), a QPI read at CLKDIV 1 is
// 88 HCLK, and even a bare opcode at CLKDIV 4 is 80 HCLK.

module ahb_qspi #(
  parameter int ADDR_WIDTH = 12,
  parameter int DATA_WIDTH = 32,
  // A memory-mapped stream only continues while fewer than this many HCLK
  // cycles have passed since it started; after that the next access closes
  // CE# and starts a new transaction. The APS6404L allows CE# low for at most
  // tCEM = 8 us so that it can refresh: 48 cycles at 10 MHz plus one further
  // quad word at CLKDIV 0 (16 cycles) stays inside 80 cycles.
  parameter int STREAM_MAX_CYCLES = 48,
  // Most wait cycles a PSRAM transfer may use and still meet tCEM at CLKDIV 0
  // (the tcem formal task proves the bound). The APS6404L needs 6 for 0xEB
  // and 4 for 0x0B in QPI mode.
  parameter int PSRAM_MAX_DUMMY = 8
) (
  input  logic                  HCLK,
  input  logic                  HRESETn,

  // AHB-Lite interface
  // Master -> Slave
  input  logic [ADDR_WIDTH-1:0] HADDR,
  input  logic [2:0]            HBURST,
  input  logic                  HMASTLOCK,
  input  logic [3:0]            HPROT,
  input  logic [2:0]            HSIZE,
  input  logic [1:0]            HTRANS,
  input  logic [DATA_WIDTH-1:0] HWDATA,
  input  logic                  HWRITE,

  // Slave -> Master
  output logic [DATA_WIDTH-1:0] HRDATA,
  output logic                  HREADYOUT,
  output logic                  HRESP,

  // Decoder Signals
  input  logic                  HREADYIN,
  input  logic                  HSEL,

  // Memory-aperture sideband. Stage 4 consumes these signals.
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic                  HMEMSEL,
  input  logic [22:0]           HMEMADDR,
  /* verilator lint_on UNUSEDSIGNAL */

  output logic                  qspi_sck_o,
  output logic [1:0]            qspi_ce_n_o,
  input  logic [3:0]            qspi_sio_i,
  output logic [3:0]            qspi_sio_o,
  output logic [3:0]            qspi_sio_oe,

  output logic                  irq
);

  localparam logic [2:0] REG_CTRL   = 3'd0; // 0x00
  localparam logic [2:0] REG_CMD    = 3'd1; // 0x04
  localparam logic [2:0] REG_STATUS = 3'd2; // 0x08
  localparam logic [2:0] REG_ADDR   = 3'd3; // 0x0C
  localparam logic [2:0] REG_DATA   = 3'd4; // 0x10
  localparam logic [2:0] REG_MEMCFG = 3'd5; // 0x14

  // MEMCFG reset value: the window reaches the PSRAM, and a QPI read (0xEB)
  // waits the APS6404L's 6 cycles.
  localparam logic [7:0] MEMCFG_DUMMY_RESET = 8'd6;

  // N25Q032A commands that are allowed while CTRL.FLASH_WRITE_EN is clear:
  // reads, ID and status/register reads, write disable and reset. Anything
  // else (program, erase, register writes, write enable, OTP, lock) is refused
  // with WRITE_BLOCKED, as is any NOR command with a writing data phase.
  function automatic logic nor_read_only_opcode(input logic [7:0] op);
    unique case (op)
      8'h03, 8'h0B, 8'h3B, 8'hBB, 8'h6B, 8'hEB,   // READ, FAST_READ, dual/quad variants
      8'h9E, 8'h9F, 8'hAF, 8'h5A,                 // RDID, MIORDID, RDSFDP
      8'h05, 8'h70, 8'h85, 8'h65, 8'hB5,          // RDSR, RFSR, RDVCR, RDVECR, RDNVCR
      8'h4B, 8'hE8,                               // ROTP, RDLR
      8'h04, 8'h66, 8'h99:                        // WRDI, RSTEN, RST
        nor_read_only_opcode = 1'b1;
      default:
        nor_read_only_opcode = 1'b0;
    endcase
  endfunction

  localparam logic [7:0] MEM_READ_OPCODE = 8'h03;
  localparam logic [7:0] MEM_QUAD_READ_OPCODE = 8'hEB;
  localparam logic [7:0] MEM_WRITE_OPCODE = 8'h02;

  function automatic logic [31:0] mapped_write_payload(input logic [31:0] value, input logic [1:0] address, input logic [2:0] size);
    unique case (size)
      3'b000: begin
        unique case (address)
          2'b00: mapped_write_payload = {24'h000000, value[7:0]};
          2'b01: mapped_write_payload = {24'h000000, value[15:8]};
          2'b10: mapped_write_payload = {24'h000000, value[23:16]};
          default: mapped_write_payload = {24'h000000, value[31:24]};
        endcase
      end

      3'b001: mapped_write_payload = address[1] ? {16'h0000, value[31:16]} : {16'h0000, value[15:0]};
      default: mapped_write_payload = value;
    endcase
  endfunction

  function automatic logic [31:0] mapped_read_result(input logic [31:0] value, input logic [1:0] address, input logic [2:0] size);
    unique case (size)
      3'b000: begin
        unique case (address)
          2'b00: mapped_read_result = {24'h000000, value[7:0]};
          2'b01: mapped_read_result = {16'h0000, value[7:0], 8'h00};
          2'b10: mapped_read_result = {8'h00, value[7:0], 16'h0000};
          default: mapped_read_result = {value[7:0], 24'h000000};
        endcase
      end

      3'b001: mapped_read_result = address[1] ? {value[15:0], 16'h0000} : {16'h0000, value[15:0]};
      default: mapped_read_result = value;
    endcase
  endfunction

  // CTRL
  logic       ctrl_cpha;
  logic       ctrl_cpol;
  logic       ctrl_quad_mode;
  logic       ctrl_flash_write_en;
  logic       ctrl_ie_done;
  logic       ctrl_ie_err;
  logic [7:0] ctrl_clkdiv;

  // CMD
  // [0]     START
  // [1]     DIR, DATA phase only: 0=write, 1=read
  // [2]     ADDR_EN
  // [3]     DATA_EN
  // [4]     TARGET, 0=PSRAM, 1=NOR
  // [7:5]   reserved
  // [15:8]  DUMMY
  // [23:16] OPCODE
  logic       cmd_dir;
  logic       cmd_addr_en;
  logic       cmd_data_en;
  logic       cmd_target;
  logic [7:0] cmd_dummy;
  logic [7:0] cmd_opcode;

  logic [23:0] address_reg;
  logic [31:0] data_reg;

  // MEMCFG
  // [0]     TARGET, 0=PSRAM, 1=NOR, for memory-window accesses
  // [15:8]  DUMMY, wait cycles of a QPI window read (single-bit reads use 0x03, no wait)
  logic       memcfg_target;
  logic [7:0] memcfg_dummy;

  // STATUS
  logic status_init_done;
  logic status_done;
  logic status_rx_valid;
  logic status_cfg_err;
  logic status_write_blocked;
  logic status_addr_err;

  // CPU-driven PSRAM initialisation tracking
  // APS6404L starts in single-bit SPI mode. A successful bare PSRAM 0x35
  // command in single-bit mode marks the SPI -> QPI initialisation complete.
  typedef enum logic {
    INIT_WAIT_QPI_CMD,
    INIT_COMPLETE
  } init_state_t;

  init_state_t init_state;
  logic        init_cmd_in_flight;

  typedef enum logic [2:0] {
    MEM_IDLE,
    MEM_START,
    MEM_WAIT_WORD,
    MEM_STREAM_READY,
    MEM_CONTINUE,
    MEM_STOP,
    MEM_RESTART_STOP
  } mem_state_t;

  mem_state_t mem_state;
  logic [22:0] mem_address;
  logic        mem_write;
  logic        mem_target;
  logic [2:0]  mem_size;
  logic [31:0] mem_write_data;
  logic [31:0] mem_read_data;
  logic        mem_complete;
  logic        mem_error_pending;

  // AHB pipeline
  logic       access;
  logic       transfer_valid;
  logic       write_pending;
  logic       read_pending;
  logic       access_error_r;
  logic [2:0] register_r;
  logic [3:0] byte_select;
  logic [3:0] byte_select_r;

  // QSPI core interface
  logic        core_start;
  logic        manual_core_start;
  logic        mapped_core_start;
  logic        core_busy;
  // The engine reports busy only from the cycle after it sees start. A start
  // pulse already issued counts as busy too, so nothing else is accepted (or
  // launched) into the gap between the pulse and core_busy.
  logic        engine_busy;
  // Who started the transfer now in the engine: 1 = memory window, 0 = CMD
  // register. Completion (DONE, RX_VALID, DATA) is credited by this, not by
  // whether a window access happens to be pending when the transfer ends.
  logic        owner_mapped;
  logic        core_done;
  logic        core_rx_valid;
  logic [31:0] core_read_data;

  logic        core_dir;
  logic        core_addr_en;
  logic        core_data_en;
  logic [7:0]  core_dummy;
  logic [7:0]  core_opcode;
  logic [23:0] core_address;
  logic [31:0] core_write_data;

  logic        core_target;
  logic        core_word_done;
  logic        core_stream_enable;
  logic        core_stream_next;
  logic        core_stream_stop;
  logic [31:0] core_stream_write_data;
  logic [2:0] core_data_bytes;
  logic [2:0] core_stream_data_bytes;

  // START checks
  logic start_requested;
  logic start_dir;
  logic start_addr_en;
  logic start_data_en;
  logic start_target;
  logic [7:0] start_dummy;
  logic [7:0] start_opcode;
  logic start_rejected;
  logic psram_init_reset;
  logic start_blocked_flash;
  logic start_bad_address;
  logic start_bad_mode;
  logic start_busy_error;
  logic start_accepted;
  logic ctrl_write_while_busy;
  logic cfg_error_event;
  logic write_blocked_event;
  logic addr_error_event;
  logic mem_request;
  logic mem_active;
  logic mem_bad_access;
  logic mem_cfg_error;
  logic mem_start_write_blocked;
  logic mem_start_addr_error;
  logic mem_start_error;
  logic mem_continue_ok;
  logic mem_sequential;
  logic [22:0] mem_next_address;
  logic [7:0]  stream_cycles;
  logic        stream_expired;

  // Two-cycle AHB error response
  logic error_first_cycle;
  logic error_second_cycle;

  assign access = HSEL && HREADYIN && HTRANS[1];

  assign mem_request        = HMEMSEL && HREADYIN && HTRANS[1];
  assign mem_active         = mem_state != MEM_IDLE;
  assign engine_busy        = core_busy || manual_core_start || mapped_core_start;
  assign mem_bad_access = mem_request && ((HSIZE > 3'b010) || ((HSIZE == 3'b001) && HMEMADDR[0]) || ((HSIZE == 3'b010) && (HMEMADDR[1:0] != 2'b00)));

  // Checks against CTRL and MEMCFG, made in MEM_START rather than in the
  // address phase: a CTRL or MEMCFG write's data phase can share a cycle with
  // the window's address phase, and that write comes first in program order.
  // By MEM_START it has landed, and the stalled window access keeps anything
  // else off the bus. A failing check is refused like a misaligned access:
  // AHB ERROR plus a STATUS flag.
  //  - CFG_ERR: SPI mode 1 or 2 (only modes 0 and 3, as for a manual START),
  //    or a PSRAM access outside the tCEM policy (QPI, CLKDIV 0, read wait
  //    cycles at most PSRAM_MAX_DUMMY).
  //  - WRITE_BLOCKED: a write to the NOR (the window never writes the NOR).
  //  - ADDR_ERR: a NOR address past 4 MiB (HMEMADDR[22]).
  assign mem_cfg_error = (mem_state == MEM_START) &&
                         ((ctrl_cpha != ctrl_cpol) ||
                          (!memcfg_target && (!ctrl_quad_mode || (ctrl_clkdiv != 8'h00) ||
                                              (!mem_write && (memcfg_dummy > 8'(PSRAM_MAX_DUMMY))))));
  assign mem_start_write_blocked = (mem_state == MEM_START) && !mem_cfg_error && memcfg_target && mem_write;
  assign mem_start_addr_error    = (mem_state == MEM_START) && !mem_cfg_error && !mem_start_write_blocked &&
                                   memcfg_target && mem_address[22];
  assign mem_start_error         = mem_cfg_error || mem_start_write_blocked || mem_start_addr_error;

  // A request in MEM_STREAM_READY follows the previous window data phase
  // directly, so MEMCFG cannot have changed in between; these checks may use
  // it in the address phase. A request that does not continue restarts
  // through MEM_START and is checked there.
  assign mem_continue_ok = !(memcfg_target && (HWRITE || HMEMADDR[22])) && (memcfg_target == mem_target);

  assign stream_expired = stream_cycles >= 8'(STREAM_MAX_CYCLES);
  // Not across the top of the window: mem_next_address wraps from 0x7F_FFFF
  // to 0, but the APS6404L datasheet (Rev 2.3) does not say what a burst
  // does past its last address (A[22:0]), so an access at 0 starts a new
  // transfer with its own address.
  assign mem_sequential = mem_request && !mem_bad_access && mem_continue_ok && !stream_expired && (HMEMADDR == mem_next_address) &&
                          (HMEMADDR != 23'h000000) && (HWRITE == mem_write);

  assign mem_next_address = mem_address + ((mem_size == 3'b000) ? 23'd1 : (mem_size == 3'b001) ? 23'd2 : 23'd4);

  assign core_start = manual_core_start || mapped_core_start;

  assign core_dir               = mapped_core_start ? !mem_write : cmd_dir;
  assign core_addr_en           = mapped_core_start ? 1'b1 : cmd_addr_en;
  assign core_data_en           = mapped_core_start ? 1'b1 : cmd_data_en;
  assign core_target            = mapped_core_start ? mem_target : cmd_target;
  assign core_dummy             = mapped_core_start ? ((mem_write || !ctrl_quad_mode) ? 8'h00 : memcfg_dummy) : cmd_dummy;
  assign core_opcode            = mapped_core_start ? (mem_write ? MEM_WRITE_OPCODE : (ctrl_quad_mode ? MEM_QUAD_READ_OPCODE : MEM_READ_OPCODE)) : cmd_opcode;
  assign core_address           = mapped_core_start ? {1'b0, mem_address} : address_reg;
  assign core_write_data        = mapped_core_start ? mem_write_data : data_reg;
  assign core_data_bytes        = mapped_core_start ? ((mem_size == 3'b000) ? 3'd1 : (mem_size == 3'b001) ? 3'd2 : 3'd4) : 3'd4;
  // The continuation is consumed in MEM_CONTINUE, the streamed transfer's data
  // phase, when the bus already carries the next address phase. Its size and
  // byte lane therefore come from mem_size / mem_address, registered from its
  // own address phase in MEM_STREAM_READY, never from HSIZE / HMEMADDR.
  assign core_stream_data_bytes = (mem_size == 3'b000) ? 3'd1 : (mem_size == 3'b001) ? 3'd2 : 3'd4;
  assign core_stream_enable     = mapped_core_start;
  assign core_stream_next       = mem_state == MEM_CONTINUE;
  assign core_stream_stop       = (mem_state == MEM_STOP) || (mem_state == MEM_RESTART_STOP);
  assign core_stream_write_data = mapped_write_payload(HWDATA, mem_address[1:0], mem_size);

  // AHB access size / byte lanes
  always_comb begin
    byte_select    = 4'b0000;
    transfer_valid = 1'b0;

    unique case (HSIZE)
      3'b000: begin
        // Byte access
        byte_select    = 4'b0001 << HADDR[1:0];
        transfer_valid = 1'b1;
      end

      3'b001: begin
        // Halfword access
        if (!HADDR[0]) begin
          byte_select    = HADDR[1] ? 4'b1100 : 4'b0011;
          transfer_valid = 1'b1;
        end
      end

      3'b010: begin
        // Word access
        if (HADDR[1:0] == 2'b00) begin
          byte_select    = 4'b1111;
          transfer_valid = 1'b1;
        end
      end

      default: begin
        byte_select    = 4'b0000;
        transfer_valid = 1'b0;
      end
    endcase

    // Six implemented registers inside the local 4 KiB peripheral window.
    if ((HADDR[11:5] != 7'h00) || (HADDR[4:2] > REG_MEMCFG)) transfer_valid = 1'b0;
  end

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      write_pending  <= 1'b0;
      read_pending   <= 1'b0;
      access_error_r <= 1'b0;
      register_r     <= 3'd0;
      byte_select_r  <= 4'b0000;
    end else begin
      write_pending  <= access && HWRITE;
      read_pending   <= access && !HWRITE;
      access_error_r <= access && !transfer_valid;
      register_r     <= HADDR[4:2];
      byte_select_r  <= byte_select;
    end
  end

  // Effective CMD byte-0 fields for a write that may update CMD and START
  // in the same AHB transfer.
  assign start_dir     = byte_select_r[0] ? HWDATA[1] : cmd_dir;
  assign start_addr_en = byte_select_r[0] ? HWDATA[2] : cmd_addr_en;
  assign start_data_en = byte_select_r[0] ? HWDATA[3] : cmd_data_en;
  assign start_target  = byte_select_r[0] ? HWDATA[4] : cmd_target;
  assign start_dummy   = byte_select_r[1] ? HWDATA[15:8]  : cmd_dummy;
  assign start_opcode  = byte_select_r[2] ? HWDATA[23:16] : cmd_opcode;

  assign start_requested = write_pending && !access_error_r && (register_r == REG_CMD) && byte_select_r[0] && HWDATA[0];
  assign start_busy_error = start_requested && engine_busy;

  // Only SPI modes 0 and 3 are supported:
  //   CPOL=0 CPHA=0
  //   CPOL=1 CPHA=1
  // tCEM policy (see the top of the file): every PSRAM command runs at
  // CLKDIV 0; one with an address or data phase also needs QPI and at most
  // PSRAM_MAX_DUMMY wait cycles. Bare opcodes (0x35 enter QPI, 0x66/0x99
  // reset, 0xF5 exit QPI) may be single-bit.
  assign start_bad_mode = start_requested && !engine_busy &&
                          ((ctrl_cpha != ctrl_cpol) ||
                           (!start_target &&
                            ((ctrl_clkdiv != 8'h00) ||
                             ((start_addr_en || start_data_en) && !ctrl_quad_mode) ||
                             (start_data_en && (start_dummy > 8'(PSRAM_MAX_DUMMY))))));

  // APS6404L uses a 23-bit address.
  assign start_bad_address = start_requested && !engine_busy && start_addr_en && !start_target && address_reg[23];

  // Without FLASH_WRITE_EN, a NOR command may only be one of the read-only
  // opcodes, and may not have a writing data phase. DIR is only the DATA
  // direction: an erase (0x20, 0xD8, 0xC7) has no data phase at all, so the
  // opcode has to be checked too.
  assign start_blocked_flash = start_requested && !engine_busy && start_target && !ctrl_flash_write_en &&
                               ((start_data_en && !start_dir) || !nor_read_only_opcode(start_opcode));

  assign ctrl_write_while_busy = write_pending && !access_error_r && (register_r == REG_CTRL) && engine_busy;
  assign cfg_error_event       = ctrl_write_while_busy || start_busy_error || start_bad_mode || mem_bad_access || mem_cfg_error;
  assign write_blocked_event   = start_blocked_flash || mem_start_write_blocked;
  assign addr_error_event      = start_bad_address || mem_start_addr_error;
  assign start_accepted        = start_requested && !engine_busy && !start_bad_mode && !start_bad_address && !start_blocked_flash;
  assign start_rejected        = start_requested && !start_accepted;

  // A PSRAM reset (0x99) or Exit Quad Mode (0xF5) takes the device back to
  // SPI mode, so the QPI initialisation has to be done again.
  assign psram_init_reset = start_accepted && !start_target && ((start_opcode == 8'h99) || (start_opcode == 8'hF5));

  // --- AHB Write Logic -------------------------------------------------------

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      ctrl_cpha           <= 1'b0;
      ctrl_cpol           <= 1'b0;
      ctrl_quad_mode      <= 1'b0;
      ctrl_flash_write_en <= 1'b0;
      ctrl_ie_done        <= 1'b0;
      ctrl_ie_err         <= 1'b0;
      ctrl_clkdiv         <= 8'h00;

      cmd_dir             <= 1'b0;
      cmd_addr_en         <= 1'b0;
      cmd_data_en         <= 1'b0;
      cmd_target          <= 1'b0;
      cmd_dummy           <= 8'h00;
      cmd_opcode          <= 8'h00;

      address_reg         <= 24'h000000;
      data_reg            <= 32'h0000_0000;

      memcfg_target       <= 1'b0;
      memcfg_dummy        <= MEMCFG_DUMMY_RESET;

      status_init_done     <= 1'b0;
      status_done          <= 1'b0;
      status_rx_valid      <= 1'b0;
      status_cfg_err       <= 1'b0;
      status_write_blocked <= 1'b0;
      status_addr_err      <= 1'b0;

      init_state         <= INIT_WAIT_QPI_CMD;
      init_cmd_in_flight <= 1'b0;
      manual_core_start         <= 1'b0;
    end else begin
      manual_core_start <= 1'b0;

      // STATUS W1C fields. Hardware events later in this block have priority
      // over software clears if both happen in the same cycle.
      if (write_pending && !access_error_r && (register_r == REG_STATUS) && byte_select_r[0]) begin
        if (HWDATA[2]) status_done          <= 1'b0;
        if (HWDATA[3]) status_rx_valid      <= 1'b0;
        if (HWDATA[4]) status_cfg_err       <= 1'b0;
        if (HWDATA[5]) status_write_blocked <= 1'b0;
        if (HWDATA[6]) status_addr_err      <= 1'b0;
      end

      if (write_pending && !access_error_r) begin
        unique case (register_r)
          REG_CTRL: begin
            // CTRL writes while BUSY are ignored.
            if (!engine_busy) begin
              if (byte_select_r[0]) begin
                ctrl_cpha           <= HWDATA[0];
                ctrl_cpol           <= HWDATA[1];
                ctrl_quad_mode      <= HWDATA[2];
                ctrl_flash_write_en <= HWDATA[3];
                ctrl_ie_done        <= HWDATA[4];
                ctrl_ie_err         <= HWDATA[5];
              end

              if (byte_select_r[1]) ctrl_clkdiv <= HWDATA[15:8];
            end
          end

          REG_CMD: begin
            // A refused START (busy, bad mode, bad address, blocked NOR
            // command) leaves CMD unchanged. Descriptor-only writes while
            // BUSY remain permitted because the core latches the active
            // transaction descriptor at START.
            if (!start_rejected) begin
              if (byte_select_r[0]) begin
                cmd_dir     <= HWDATA[1];
                cmd_addr_en <= HWDATA[2];
                cmd_data_en <= HWDATA[3];
                cmd_target  <= HWDATA[4];
              end

              if (byte_select_r[1]) cmd_dummy  <= HWDATA[15:8];
              if (byte_select_r[2]) cmd_opcode <= HWDATA[23:16];
            end

            if (start_accepted) begin
              manual_core_start <= 1'b1;

              // CPU-driven APS6404L single-bit SPI -> QPI initialisation.
              if ((init_state == INIT_WAIT_QPI_CMD) && !ctrl_quad_mode && !start_target && !start_addr_en && !start_data_en && (start_opcode == 8'h35)) begin
                init_cmd_in_flight <= 1'b1;
              end
            end

            if (psram_init_reset) begin
              init_cmd_in_flight <= 1'b0;
              init_state         <= INIT_WAIT_QPI_CMD;
              status_init_done   <= 1'b0;
            end
          end

          REG_MEMCFG: begin
            if (byte_select_r[0]) memcfg_target <= HWDATA[0];
            if (byte_select_r[1]) memcfg_dummy  <= HWDATA[15:8];
          end

          REG_ADDR: begin
            if (byte_select_r[0]) address_reg[7:0]   <= HWDATA[7:0];
            if (byte_select_r[1]) address_reg[15:8]  <= HWDATA[15:8];
            if (byte_select_r[2]) address_reg[23:16] <= HWDATA[23:16];
          end

          REG_DATA: begin
            if (byte_select_r[0]) data_reg[7:0]   <= HWDATA[7:0];
            if (byte_select_r[1]) data_reg[15:8]  <= HWDATA[15:8];
            if (byte_select_r[2]) data_reg[23:16] <= HWDATA[23:16];
            if (byte_select_r[3]) data_reg[31:24] <= HWDATA[31:24];
          end

          default: begin
            // STATUS W1C handled above.
          end
        endcase
      end

      if (core_done && !owner_mapped) begin
        status_done <= 1'b1;

        // A PSRAM reset accepted in the cycle the 0x35 completes comes after
        // it, so it wins.
        if (init_cmd_in_flight && !psram_init_reset) begin
          init_cmd_in_flight <= 1'b0;
          init_state         <= INIT_COMPLETE;
          status_init_done   <= 1'b1;
        end
      end

      if (core_rx_valid && !owner_mapped) begin
        status_rx_valid <= 1'b1;

        // Retain the shared DATA-register behaviour: completed RX replaces
        // the previous transmit word.
        data_reg <= core_read_data;
      end

      if (cfg_error_event)     status_cfg_err       <= 1'b1;
      if (write_blocked_event) status_write_blocked <= 1'b1;
      if (addr_error_event)    status_addr_err      <= 1'b1;
    end
  end

  // --- Memory-mapped transaction control -----------------------------------

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      mem_state         <= MEM_IDLE;
      mem_address       <= 23'h000000;
      mem_write         <= 1'b0;
      mem_target        <= 1'b0;
      mem_size          <= 3'b010;
      mem_write_data    <= 32'h0000_0000;
      mem_read_data     <= 32'h0000_0000;
      mem_complete      <= 1'b0;
      mem_error_pending <= 1'b0;
      mapped_core_start <= 1'b0;
      stream_cycles     <= 8'h00;
    end else begin
      // Cycles since the current mapped transaction started (saturating).
      if (mapped_core_start || !mem_active) stream_cycles <= 8'h00;
      else if (!stream_expired) stream_cycles <= stream_cycles + 8'h01;

      mem_complete      <= 1'b0;
      mem_error_pending <= 1'b0;
      mapped_core_start <= 1'b0;

      unique case (mem_state)
        MEM_IDLE: begin
          if (mem_request) begin
            if (mem_bad_access) begin
              mem_error_pending <= 1'b1;
            end else begin
              mem_address <= HMEMADDR;
              mem_write   <= HWRITE;
              mem_size    <= HSIZE;
              mem_state   <= MEM_START;
            end
          end
        end

        MEM_START: begin
          mem_target <= memcfg_target;
          if (mem_start_error) begin
            mem_error_pending <= 1'b1;
            mem_state         <= MEM_IDLE;
          // Wait for the engine, including a manual START already issued to it.
          end else if (!engine_busy) begin
            if (mem_write) mem_write_data <= mapped_write_payload(HWDATA, mem_address[1:0], mem_size);
            mapped_core_start <= 1'b1;
            mem_state <= MEM_WAIT_WORD;
          end
        end

        MEM_WAIT_WORD: begin
          if (core_word_done) begin
            if (!mem_write) mem_read_data <= mapped_read_result(core_read_data, mem_address[1:0], mem_size);
            mem_complete <= 1'b1;
            mem_state <= MEM_STREAM_READY;
          end
        end

        MEM_STREAM_READY: begin
          if (mem_request) begin
            if (mem_bad_access) begin
              mem_error_pending <= 1'b1;
              mem_state <= MEM_STOP;
            end else if (mem_sequential) begin
              mem_address <= HMEMADDR;
              mem_size    <= HSIZE;
              mem_state   <= MEM_CONTINUE;
            end else begin
              mem_address <= HMEMADDR;
              mem_write   <= HWRITE;
              mem_state   <= MEM_RESTART_STOP;
              mem_size    <= HSIZE;
            end
          end else begin
            mem_state <= MEM_STOP;
          end
        end

        MEM_CONTINUE: begin
          mem_state <= MEM_WAIT_WORD;
        end

        MEM_STOP: begin
          if (mem_request) begin
            if (mem_bad_access) begin
              mem_error_pending <= 1'b1;
              if (core_done) mem_state <= MEM_IDLE;
            end else begin
              mem_address <= HMEMADDR;
              mem_write   <= HWRITE;
              mem_state   <= core_done ? MEM_START : MEM_RESTART_STOP;
              mem_size    <= HSIZE;
            end
          end else if (core_done) begin
            mem_state <= MEM_IDLE;
          end
        end

        MEM_RESTART_STOP: begin
          if (core_done) mem_state <= MEM_START;
        end

        default: mem_state <= MEM_IDLE;
      endcase
    end
  end

  // --- AHB Read Logic --------------------------------------------------------

  always_comb begin
    HRDATA = '0;
    if (mem_complete && !mem_write) begin
      HRDATA = mem_read_data;
    end else if (read_pending && !access_error_r) begin
      unique case (register_r)
        REG_CTRL: begin
          HRDATA[0]    = ctrl_cpha;
          HRDATA[1]    = ctrl_cpol;
          HRDATA[2]    = ctrl_quad_mode;
          HRDATA[3]    = ctrl_flash_write_en;
          HRDATA[4]    = ctrl_ie_done;
          HRDATA[5]    = ctrl_ie_err;
          HRDATA[15:8] = ctrl_clkdiv;
        end

        REG_CMD: begin
          HRDATA[0]     = 1'b0;
          HRDATA[1]     = cmd_dir;
          HRDATA[2]     = cmd_addr_en;
          HRDATA[3]     = cmd_data_en;
          HRDATA[4]     = cmd_target;
          HRDATA[15:8]  = cmd_dummy;
          HRDATA[23:16] = cmd_opcode;
        end

        REG_STATUS: begin
          HRDATA[0] = engine_busy;
          HRDATA[1] = status_init_done;
          HRDATA[2] = status_done;
          HRDATA[3] = status_rx_valid;
          HRDATA[4] = status_cfg_err;
          HRDATA[5] = status_write_blocked;
          HRDATA[6] = status_addr_err;
        end

        REG_ADDR: HRDATA[23:0] = address_reg;
        REG_DATA: HRDATA[31:0] = data_reg;
        REG_MEMCFG: begin
          HRDATA[0]    = memcfg_target;
          HRDATA[15:8] = memcfg_dummy;
        end
        default:  HRDATA = '0;
      endcase
    end
  end

  // --- QSPI Serial engine ---------------------------------------------------

  qspi u_qspi (
    .clk          (HCLK),
    .rst_n        (HRESETn),

    .start        (core_start),
    .dir          (core_dir),
    .addr_en      (core_addr_en),
    .data_en      (core_data_en),
    .target       (core_target),

    .quad_mode    (ctrl_quad_mode),
    .cpol         (ctrl_cpol),
    .cpha         (ctrl_cpha),
    .clkdiv       (ctrl_clkdiv),

    .dummy        (core_dummy),
    .opcode       (core_opcode),
    .address      (core_address),
    .write_data   (core_write_data),
    .data_bytes        (core_data_bytes),

    // Stage 2 only adds the serial-engine continuation primitive. The manual
    // AHB register path deliberately keeps it disabled until the mapped path
    // is introduced in a later stage.
    .stream_enable     (core_stream_enable),
    .stream_next       (core_stream_next),
    .stream_stop       (core_stream_stop),
    .stream_write_data (core_stream_write_data),
    .stream_data_bytes (core_stream_data_bytes),

    .busy              (core_busy),
    .done              (core_done),
    .rx_valid          (core_rx_valid),
    .word_done         (core_word_done),
    .read_data         (core_read_data),

    .qspi_sck_o   (qspi_sck_o),
    .qspi_ce_n_o  (qspi_ce_n_o),
    .qspi_sio_i   (qspi_sio_i),
    .qspi_sio_o   (qspi_sio_o),
    .qspi_sio_oe  (qspi_sio_oe)
  );

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn)                      owner_mapped <= 1'b0;
    else if (core_start && !core_busy) owner_mapped <= mapped_core_start;
  end

  // --- AHB-Lite ERROR response ---------------------------------------------
  // Cycle 1: HRESP = 1, HREADYOUT = 0
  // Cycle 2: HRESP = 1, HREADYOUT = 1

  assign error_first_cycle = !error_second_cycle && (((write_pending || read_pending) && access_error_r) || mem_error_pending);

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) error_second_cycle <= 1'b0;
    else if (error_second_cycle) error_second_cycle <= 1'b0;
    else if (error_first_cycle) error_second_cycle <= 1'b1;
  end

  assign HRESP     = error_first_cycle || error_second_cycle;
  assign HREADYOUT = ((mem_state == MEM_IDLE) || (mem_state == MEM_STREAM_READY) || (mem_state == MEM_STOP)) && !error_first_cycle;

  // --- Combined interrupt ---------------------------------------------------
  assign irq = (status_done && ctrl_ie_done) || ((status_cfg_err || status_write_blocked || status_addr_err) && ctrl_ie_err);

endmodule
