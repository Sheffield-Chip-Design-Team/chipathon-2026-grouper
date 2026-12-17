
// SPI master transmit path: phase sequencer (CMD -> ADDR -> DUMMY -> DATA),
// SCK generation and the MOSI shift register.
//
// Timing model
// ------------
// spi_clk_en pulses once per SCK *half* period; spi_sck toggles on it. Each
// SCK period is a leading edge (idle -> active) then a trailing edge
// (active -> idle). Two pulses name the clock edge that makes each one:
//
//   sck_launch (lead_tick)  - this clock edge drives SCK's leading edge
//   sck_sample (trail_tick) - this clock edge drives SCK's trailing edge
//
// Every bit retires on its period's trailing edge, in both modes: the phase
// counters advance there and the master captures MISO there. A slave in
// CPHA=0 launches MISO on the trailing edge, so the capture sees the bit it
// held through the period; in CPHA=1 it launched on the leading edge, half a
// period earlier. Every byte occupies exactly 8 SCK periods (GRPR-SPIM-016)
// and a phase ends only after its final trailing edge (GRPR-SPIM-014).
//
// MOSI is registered and changes only together with an SCK edge, half a
// period away from the edge the slave samples on (SPIM-ISSUE-034/036):
//
//   CPHA=0  slave samples on the leading edge; MOSI changes on the trailing
//           edge, and the first bit of a phase is set up when it starts.
//   CPHA=1  slave samples on the trailing edge; MOSI changes on the leading
//           edge.
//
// The divider is held while idle, so CS_N falls a half period before the
// first SCK edge, and ST_HOLD keeps CS_N low for a half period after the last
// one (SPIM-ISSUE-025/035).

module spi_m_tx #(
  parameter int DATA_WIDTH = 8,
  parameter int FIFO_DEPTH = 4

) (
  input  logic                    clk,
  input  logic                    rst_n,

  input  logic                    spi_clk_en,

  // Control signals
  input  logic                    enable,
  input  logic                    start,

  input  logic                    cpol,
  input  logic                    cpha,

  input  logic [7:0]              opcode,
  input  logic                    cmd_en,

  input  logic                    addr_en,
  input  logic [1:0]              addr_bytes,
  input  logic [31:0]             addr,

  input  logic                    data_en,
  input  logic                    dir,          // 0 = write (drive MOSI), 1 = read
  input  logic [4:0]              dummy_cycles,
  input  logic [7:0]              data_len,     // bytes minus 1

  output logic                    busy,
  output logic                    done,

  // Data-phase handshake to the RX path
  output logic                    data_phase,
  output logic                    sck_sample,
  output logic                    sck_launch,
  output logic                    sck_active,   // SCK is running (divider free to count)
  output logic                    sck_restart,  // hold the divider: the first data bit was just loaded late

  input  logic                    flush_tx_fifo,
  input  logic [DATA_WIDTH-1:0]   tx_data,
  input  logic                    tx_write,
  output logic                    tx_full,
  output logic                    tx_empty,
  output logic                    tx_underrun,

  // SPI interface
  output logic                    spi_mosi,
  output logic                    spi_sck,
  output logic                    spi_cs_n
);

  localparam int SHIFT_CTR_W = $clog2(DATA_WIDTH) + 1;

  typedef enum logic [2:0] {
    ST_IDLE,
    ST_CMD,
    ST_ADDR,
    ST_DUMMY,
    ST_DATA,
    ST_HOLD,      // CS_N hold: SCK idle for a half period after the last edge
    ST_DONE
  } e_state;

  e_state                  state;
  e_state                  next_state;

  logic                    shift_load;
  logic                    shift_bit;
  logic                    shift_out;
  logic [DATA_WIDTH-1:0]   shift_data;
  logic [SHIFT_CTR_W-1:0]  bit_count;
  logic                    last_bit;

  logic                    fifo_read;
  logic [DATA_WIDTH-1:0]   fifo_rdata;
  logic                    tx_stall;
  logic                    data_load;

  logic [2:0]              addr_count;
  logic [7:0]              data_count;
  logic [4:0]              dummy_count;
  logic [31:0]             addr_shift;

  logic                    phase_last;    // final SCK period of the current phase
  logic                    advance;       // retire a bit this cycle


  logic                    sck_tick;
  logic                    lead_tick;        // this tick drives SCK idle -> active
  logic                    trail_tick;       // this tick drives SCK active -> idle
  logic                    shifting;         // CMD, ADDR or DATA
  logic                    tx_drive;         // MOSI carries data this period
  logic                    tx_bit;
  logic                    mosi_q;           // CPHA=1: MOSI, updated on leading edges


  // Load on entry to a shifting phase, and between bytes of ADDR/DATA.
  logic                    enter_cmd;
  logic                    enter_addr; 
  logic                    enter_data; 
  logic                    next_byte;

  logic [DATA_WIDTH-1:0]   tx_hold;
  logic                    tx_hold_valid;
  logic                    fifo_read_r;

  // A write data phase entered before its first byte reached tx_hold.
  logic                    load_pending;
  logic                    late_load;


  // ---------------------------------------------------------------------------
  // SCK generation
  // ---------------------------------------------------------------------------
  // SCK runs only in the four phases. The divider (spi_m_core) is held while
  // the core is idle and starts counting when a transfer starts, so the first
  // edge is a full half period after CS_N falls (SPIM-ISSUE-025).

  assign shifting   = (state == ST_CMD) || (state == ST_ADDR) || (state == ST_DATA);
  assign sck_active = shifting || (state == ST_DUMMY) || (state == ST_HOLD);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      spi_sck <= 1'b0;
    end else if (!shifting && (state != ST_DUMMY)) begin
      spi_sck <= cpol;
    end else if (sck_tick) begin
      spi_sck <= ~spi_sck;
    end
  end

  // spi_sck is registered, so on the tick that toggles it the old level is
  // still visible: the tick seen while SCK is idle makes the leading edge.
  assign sck_tick   = spi_clk_en && !tx_stall && (shifting || state == ST_DUMMY);
  assign lead_tick  = sck_tick && (spi_sck == cpol);
  assign trail_tick = sck_tick && (spi_sck != cpol);

  assign sck_launch = lead_tick;
  assign sck_sample = trail_tick;
  assign advance    = trail_tick;

  // ---------------------------------------------------------------------------
  // TX FIFO
  // ---------------------------------------------------------------------------
  // See the holding-register comment below for how the FIFO's one-cycle read
  // latency is absorbed.

  small_sync_fifo #(
    .DATA_WIDTH(DATA_WIDTH),
    .FIFO_DEPTH(FIFO_DEPTH)
  ) u_fifo (
    .clk    (clk),
    .rst_n  (rst_n),
    .flush  (flush_tx_fifo),
    .wdata  (tx_data),
    .write  (tx_write),
    .read   (fifo_read),
    .rdata  (fifo_rdata),
    .full   (tx_full),
    .empty  (tx_empty)
  );

  // The FIFO registers rdata, so a pop is only readable on the NEXT clock.
  // A one-entry holding register absorbs that latency: tx_hold always has the
  // byte the next load needs, and the FIFO is popped to refill it whenever it
  // is empty and the FIFO is not. The load then never reads a same-cycle pop,
  // which is what made the first data byte 0x00 (SPIM-ISSUE-010).


  // Refill whenever the holding register has room and the FIFO has a byte.
  // Deliberately independent of data_load and of tx_stall: gating the refill
  // on the load would deadlock, since the stall that the refill clears is
  // what blocks the load in the first place.
  assign fifo_read = data_en && !dir && !tx_empty &&
                     !fifo_read_r && !tx_hold_valid;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx_hold       <= '0;
      tx_hold_valid <= 1'b0;
      fifo_read_r   <= 1'b0;
    end else if (flush_tx_fifo) begin
      tx_hold       <= '0;
      tx_hold_valid <= 1'b0;
      fifo_read_r   <= 1'b0;
    end else begin
      fifo_read_r <= fifo_read;

      // A pop issued last cycle presents its data now.
      if (fifo_read_r) begin
        tx_hold       <= fifo_rdata;
        tx_hold_valid <= 1'b1;
      end else if (data_load) begin
        tx_hold_valid <= 1'b0;
      end
    end
  end

  // Stall SCK if the data phase needs a byte the CPU has not supplied yet
  // (SPIM-SPEC-009). CS_N stays low and the transfer resumes on the next
  // DATA write.
  // Only stall when a byte is genuinely still needed. Once the final byte has
  // been loaded into the shift register the holding register is legitimately
  // empty, and stalling there would hang the last byte of every transfer.
  //
  // load_pending: a write data phase was entered while tx_hold was empty
  // (always so for a data-only descriptor, whose refill cannot start before
  // START, and for a byte pushed after the previous phase ended). The entry
  // load is then skipped and done late, as soon as the byte arrives
  // (late_load); SCK stays stopped until then, and the divider restarts from
  // the load so the first bit still gets a half period of setup. Without this
  // the entry load took the empty register: the transfer sent 0x00 first and
  // every byte one place late (one-byte transfers sent only the 0x00).
  assign late_load   = load_pending && tx_hold_valid;
  assign tx_stall    = (state == ST_DATA) && !dir &&
                       (load_pending || (!tx_hold_valid && (data_count != data_len)));
  assign sck_restart = load_pending;
  // UNDERRUN means a byte is needed and the TX FIFO has none on its way: not
  // the two-cycle refill of tx_hold after every load, while the FIFO has data.
  assign tx_underrun = tx_stall && !tx_hold_valid && tx_empty && !fifo_read_r;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      load_pending <= 1'b0;
    else if (state == ST_IDLE && !start)
      load_pending <= 1'b0;
    else if (enter_data && !dir && !tx_hold_valid)
      load_pending <= 1'b1;
    else if (late_load)
      load_pending <= 1'b0;
  end

  // ---------------------------------------------------------------------------
  // Shift register and bit counter
  // ---------------------------------------------------------------------------

  shift_reg #(
    .WIDTH          (DATA_WIDTH),
    .LSB_FIRST      (0),          // SPI is MSB first -- GRPR-SPIM-003
    // Registered output: the bit to send changes on the clock edge that
    // loads or shifts, which is the edge that makes an SCK transition.
    .REGISTERED_OUT (1)
  ) u_shift_reg (
    .clk        (clk),
    .rst_n      (rst_n),
    .shift      (shift_bit),
    .load       (shift_load),
    .load_value (shift_data),
    .in         (1'b0),
    /* verilator lint_off PINCONNECTEMPTY */
    .value_out  (),
    /* verilator lint_on PINCONNECTEMPTY */
    .out        (shift_out)
  );

  // Move to the next bit as each one retires. After the last bit of a byte
  // the next byte (or phase) is loaded instead, by shift_load.
  assign shift_bit = advance && shifting && !last_bit;

  assign last_bit = (bit_count == SHIFT_CTR_W'(DATA_WIDTH - 1));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      bit_count <= '0;
    else if (shift_load)
      bit_count <= '0;
    else if (advance && shifting)
      bit_count <= last_bit ? '0 : (bit_count + 1'b1);
  end

  // Source of each byte. The address phase sends the LOW-order ADDR_BYTES+1
  // bytes, MSB-first within that field (SPIM-ISSUE-012): addr_shift is
  // pre-aligned at start so the byte to send is always [31:24].
  // Keyed on next_state, not state: shift_load is asserted on the cycle that
  // *enters* a phase, while state still holds the previous one.
  always_comb begin
    unique case (next_state)
      ST_CMD:  shift_data = opcode;
      // At a mid-phase byte boundary addr_shift has not yet shifted (it does
      // so on this same clock edge), so take the next byte directly. Entered
      // straight from IDLE (no command phase), addr_shift is being aligned on
      // this same edge too, so take the first byte from addr itself.
      ST_ADDR: shift_data = (state == ST_IDLE) ? addr[8*addr_bytes +: 8] :
                            next_byte          ? addr_shift[23:16] : addr_shift[31:24];
      ST_DATA: shift_data = tx_hold;
      default: shift_data = '0;
    endcase
  end

  assign enter_cmd  = (state != ST_CMD)  && (next_state == ST_CMD);
  assign enter_addr = (state != ST_ADDR) && (next_state == ST_ADDR);
  assign enter_data = (state != ST_DATA) && (next_state == ST_DATA);

  // Mid-phase byte boundary: retiring the last bit with more bytes to come.
  assign next_byte = advance && last_bit &&
                     ((state == ST_ADDR && (addr_count != {1'b0, addr_bytes})) ||
                      (state == ST_DATA && (data_count != data_len)));

  assign shift_load = enter_cmd || enter_addr || enter_data || next_byte || late_load;

  // The loads that consume a byte from the TX FIFO: write data phases only.
  // An entry load with tx_hold empty consumes nothing; late_load takes the
  // byte instead. A read must not consume a byte prefetched for a later
  // write (SPIM-ISSUE-041: it was dropped, and that write then hung).
  assign data_load  = !dir && ((enter_data && tx_hold_valid) ||
                               (next_byte && (state == ST_DATA)) || late_load);

  // ---------------------------------------------------------------------------
  // Phase sequencer
  // ---------------------------------------------------------------------------
  // phase_last is true on the SCK period that completes the current phase.

  always_comb begin
    unique case (state)
      ST_CMD:   phase_last = last_bit;
      ST_ADDR:  phase_last = last_bit && (addr_count == {1'b0, addr_bytes});
      ST_DUMMY: phase_last = (dummy_count == dummy_cycles - 5'd1);
      ST_DATA:  phase_last = last_bit && (data_count == data_len);
      default:  phase_last = 1'b0;
    endcase
  end

  // The phase that follows whichever one is finishing.
  function automatic e_state after_cmd();
    if (addr_en)             return ST_ADDR;
    else if (dummy_cycles != 0) return ST_DUMMY;
    else if (data_en)        return ST_DATA;
    else                     return ST_HOLD;
  endfunction

  function automatic e_state after_addr();
    if (dummy_cycles != 0)   return ST_DUMMY;
    else if (data_en)        return ST_DATA;
    else                     return ST_HOLD;
  endfunction

  always_comb begin : next_state_logic
    next_state = state;

    unique case (state)
      ST_IDLE: begin
        if (start && enable) begin
          if (cmd_en)                 next_state = ST_CMD;
          else if (addr_en)           next_state = ST_ADDR;
          else if (dummy_cycles != 0) next_state = ST_DUMMY;
          else if (data_en)           next_state = ST_DATA;
          else                        next_state = ST_DONE;
        end
      end

      ST_CMD:   if (advance && phase_last) next_state = after_cmd();
      ST_ADDR:  if (advance && phase_last) next_state = after_addr();

      // Dummy cycles are counted in whole SCK periods (SPIM-ISSUE-006).
      ST_DUMMY: if (advance && phase_last) next_state = data_en ? ST_DATA : ST_HOLD;

      ST_DATA:  if (advance && phase_last) next_state = ST_HOLD;

      // SCK is idle; CS_N stays low until the next divider tick, a half
      // period after the last trailing edge.
      ST_HOLD:  if (spi_clk_en) next_state = ST_DONE;

      ST_DONE:  next_state = ST_IDLE;

      default:  next_state = ST_IDLE;
    endcase
  end

  // Shift storage only: no reset. Loaded on start and only read in ST_ADDR.
  // Left-align the low-order (addr_bytes+1) bytes so the first byte to
  // transmit sits in [31:24].
  always_ff @(posedge clk)
    if (state == ST_IDLE) begin
      if (start) begin
        unique case (addr_bytes)
          2'd0: addr_shift <= {addr[7:0],  24'h0};
          2'd1: addr_shift <= {addr[15:0], 16'h0};
          2'd2: addr_shift <= {addr[23:0],  8'h0};
          2'd3: addr_shift <= addr;
        endcase
      end
    end else if (advance && state == ST_ADDR && last_bit)
      addr_shift <= {addr_shift[23:0], 8'h00};

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state       <= ST_IDLE;
      addr_count  <= '0;
      data_count  <= '0;
      dummy_count <= '0;
    end else begin
      state <= next_state;

      if (state == ST_IDLE) begin
        addr_count  <= '0;
        data_count  <= '0;
        dummy_count <= '0;
      end else if (advance) begin
        if (state == ST_ADDR && last_bit) begin
          addr_count <= addr_count + 1'b1;
        end

        if (state == ST_DUMMY)
          dummy_count <= dummy_count + 1'b1;

        if (state == ST_DATA && last_bit)
          data_count <= data_count + 1'b1;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Outputs
  // ---------------------------------------------------------------------------
  
  // Drive MOSI only while actually transmitting; hold low during a read data
  // phase and the dummy phase (SPIM-ISSUE-009).
  assign tx_drive = (state == ST_CMD) || (state == ST_ADDR) ||
                    ((state == ST_DATA) && !dir);
  assign tx_bit   = tx_drive && shift_out;

  // CPHA=1: the slave samples on the trailing edge, where tx_bit changes, so
  // MOSI takes the bit half a period earlier, on the leading edge.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      mosi_q <= 1'b0;
    else if (state == ST_IDLE)
      mosi_q <= 1'b0;
    else if (lead_tick)
      mosi_q <= tx_bit;
  end

  assign spi_mosi = cpha ? mosi_q : tx_bit;

  // CS_N covers the whole transfer, ST_HOLD and ST_DONE included.
  assign spi_cs_n = (state == ST_IDLE);

  assign busy       = (state != ST_IDLE);
  assign done       = (state == ST_DONE);
  assign data_phase = (state == ST_DATA);

endmodule
