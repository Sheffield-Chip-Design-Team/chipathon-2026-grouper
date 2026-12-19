// AHB-Lite SPI slave: four shared register bytes each way and four events.
//
// Specification and host protocol: docs/blocks/spi_s/
//
// Host side: SPI mode 0, MSB first, SCK <= HCLK/10. The first byte of every
// transaction is a command, {write, 3'b0, address[3:0]}, and STATUS comes back
// during it. Data bytes follow; the address steps after each, stopping at 0xF.
//   0x0      R  STATUS    REPLY_READY[0] INBOX_FULL[1] DOORBELL[2]
//                         OVERWRITTEN[3] 4'hA[7:4]
//   0x1      W  DOORBELL  ring[0]
//   0x4-0x7  W  INBOX     bytes 0-3, host to CPU
//   0x8-0xB  R  OUTBOX    bytes 0-3, CPU to host
// Every other read returns 0 and every other write is ignored.
// A host read of OUTBOX consumes the reply (clears REPLY_READY, sets HOST_READ)
// only if the STATUS byte sent during its command had REPLY_READY set and the
// CPU has not written OUTBOX byte 0 since.
//
// CPU side:
//   0x00 CTRL    R/W  ENABLE[0]
//   0x04 STATUS  W1C  HOST_WROTE[0] HOST_READ[1] DOORBELL[2] OVERWRITTEN[3]
//                RO   REPLY_READY[4] BUSY[5]
//   0x08 IRQ_EN  R/W  one enable per W1C bit, same positions
//   0x0C INBOX   RO
//   0x10 OUTBOX  WO   a write covering byte 0 sets REPLY_READY; reads 0
//   0x14-end of the window: ERROR
//
// The pads arrive already synchronised to HCLK (grouper_soc_top), so the wire
// is sampled, not clocked: there is no second clock domain.

module ahb_spi_s_regs #(
  parameter int ADDR_WIDTH = 12,    // the whole decode window, so nothing aliases
  parameter int DATA_WIDTH = 32
) (
  input  logic                   HCLK,
  input  logic                   HRESETn,

  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [ADDR_WIDTH-1:0]  HADDR,
  input  logic [2:0]             HBURST,
  input  logic                   HMASTLOCK,
  input  logic [3:0]             HPROT,
  input  logic [2:0]             HSIZE,
  input  logic [1:0]             HTRANS,
  input  logic [DATA_WIDTH-1:0]  HWDATA,
  input  logic                   HWRITE,
  /* verilator lint_on UNUSEDSIGNAL */

  output logic [DATA_WIDTH-1:0]  HRDATA,
  output logic                   HREADYOUT,
  output logic                   HRESP,

  input  logic                   HREADYIN,
  input  logic                   HSEL,

  input  logic                   spi_s_ss_i,
  input  logic                   spi_s_sck_i,
  input  logic                   spi_s_mosi_i,
  output logic                   spi_s_miso_o,
  output logic                   spi_s_miso_oe,
  output logic                   spi_s_attn_o,   // REPLY_READY

  output logic                   irq
);
  import ahb3lite_pkg::*;

  localparam bit [2:0] ADDR_CTRL   = 3'd0;
  localparam bit [2:0] ADDR_STATUS = 3'd1;
  localparam bit [2:0] ADDR_IRQ_EN = 3'd2;
  localparam bit [2:0] ADDR_INBOX  = 3'd3;
  localparam bit [2:0] ADDR_OUTBOX = 3'd4;

  // Event bits, in STATUS and IRQ_EN
  localparam int EV_HOST_WROTE  = 0;
  localparam int EV_HOST_READ   = 1;
  localparam int EV_DOORBELL    = 2;
  localparam int EV_OVERWRITTEN = 3;

  logic            ctrl_enable;
  logic [3:0]      event_r;
  logic [3:0]      event_set;
  logic [3:0]      irq_en;
  logic            reply_ready;
  logic            busy;        // a host has the slave selected
  logic [3:0][7:0] inbox;
  logic [3:0][7:0] outbox;

  //--- AHB -------------------------------------------------------------------

  logic       access;
  logic       write_r;
  logic       read_r;
  logic [2:0] addr_r;
  logic [3:0] lanes_r;
  logic       reserved_r;  // the access is past OUTBOX
  logic       err_req;
  logic       err_second;
  logic       reg_wr;      // a write that lands (not an ERROR)

  assign access = HREADYIN && HSEL && HTRANS[1];

  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (~HRESETn) begin
      write_r <= 1'b0;
      read_r  <= 1'b0;
      addr_r  <= '0;
      lanes_r <= '0;
      reserved_r <= 1'b0;
    end else begin
      write_r <= access && HWRITE;
      read_r  <= access && !HWRITE;
      if (access) begin
        addr_r  <= HADDR[4:2];
        lanes_r <= generate_byte_select_32(HSIZE, HADDR[1:0]);
        reserved_r <= (HADDR[4:2] > ADDR_OUTBOX) || (HADDR[ADDR_WIDTH-1:5] != '0);
      end
    end
  end

  // Two-cycle ERROR for a write to INBOX and any access past OUTBOX. From
  // flops only: HWDATA must not reach HREADYOUT (hw/formal/hready_cone.sh).
  assign err_req = (write_r && (addr_r == ADDR_INBOX)) ||
                   ((write_r || read_r) && reserved_r);

  always_ff @(posedge HCLK, negedge HRESETn)
    if (~HRESETn) err_second <= 1'b0;
    else          err_second <= err_req;

  assign reg_wr    = write_r && !reserved_r;
  assign HREADYOUT = !err_req;
  assign HRESP     = err_req || err_second;

  always_comb begin
    HRDATA = '0;
    if (read_r)
      case (addr_r)
        ADDR_CTRL:   HRDATA[0]   = ctrl_enable;
        ADDR_STATUS: HRDATA[5:0] = {busy, reply_ready, event_r};
        ADDR_IRQ_EN: HRDATA[3:0] = irq_en;
        ADDR_INBOX:  HRDATA      = inbox;
        default: ;
      endcase
    if (reserved_r) HRDATA = '0;
  end

  //--- SPI wire --------------------------------------------------------------

  logic       armed;       // enabled, and SS has been seen high since
  logic       sck_r;
  logic       sck_rise;
  logic       sck_fall;
  logic [2:0] bit_cnt;
  logic [6:0] shift;
  logic [7:0] rx_byte;
  logic       byte_done;   // last bit of a data byte (not of the command)
  logic       have_cmd;
  logic       host_write;
  logic [3:0] host_addr;
  logic       wrote_inbox; // this transaction has written a whole INBOX byte
  logic       read_outbox; // ... or read a whole OUTBOX byte
  logic       reply_claim; // REPLY_READY as sent in this command's STATUS, and
                           // OUTBOX byte 0 not written since
  logic       outbox_wr;
  logic       in_inbox;
  logic       in_outbox;
  logic [7:0] tx_byte;

  // A pad left in GPIO mode reads 0 here, which looks like a selected slave.
  // Waiting for a high SS keeps the block idle until a real host is there.
  always_ff @(posedge HCLK, negedge HRESETn)
    if (~HRESETn) armed <= 1'b0;
    else          armed <= ctrl_enable && (armed || spi_s_ss_i);

  assign busy     = armed && !spi_s_ss_i;
  assign sck_rise = busy &&  spi_s_sck_i && !sck_r;
  assign sck_fall = busy && !spi_s_sck_i &&  sck_r;
  assign rx_byte  = {shift, spi_s_mosi_i};

  assign byte_done = sck_rise && (bit_cnt == 3'd7) && have_cmd;
  assign in_inbox  = (host_addr[3:2] == 2'b01);
  assign in_outbox = (host_addr[3:2] == 2'b10);

  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (~HRESETn) begin
      sck_r       <= 1'b0;
      bit_cnt     <= '0;
      shift       <= '0;
      have_cmd    <= 1'b0;
      host_write  <= 1'b0;
      host_addr   <= '0;
      wrote_inbox <= 1'b0;
      read_outbox <= 1'b0;
      reply_claim <= 1'b0;
    end else begin
      sck_r <= spi_s_sck_i;

      if (!busy) begin
        // SS high ends the transaction wherever it had got to
        bit_cnt     <= '0;
        have_cmd    <= 1'b0;
        wrote_inbox <= 1'b0;
        read_outbox <= 1'b0;
        reply_claim <= 1'b0;
      end else begin
        // STATUS bit 0 (REPLY_READY) goes out on this edge: the host's view
        if (sck_fall && !have_cmd && (bit_cnt == 3'd7)) reply_claim <= reply_ready;
        // A new reply after that is not the one the host was told about
        if (outbox_wr) reply_claim <= 1'b0;
      end
      if (busy && sck_rise) begin
        shift   <= rx_byte[6:0];
        bit_cnt <= bit_cnt + 3'd1;
        if (bit_cnt == 3'd7) begin
          have_cmd <= 1'b1;
          if (!have_cmd) begin
            host_write <= rx_byte[7];
            host_addr  <= rx_byte[3:0];
          end else if (host_addr != 4'hF) begin
            host_addr  <= host_addr + 4'd1;
          end
        end
        if (byte_done &&  host_write && in_inbox)  wrote_inbox <= 1'b1;
        if (byte_done && !host_write && in_outbox) read_outbox <= 1'b1;
      end
    end
  end

  assign outbox_wr = reg_wr && lanes_r[0] && (addr_r == ADDR_OUTBOX);

  // Storage only: no reset. Neither box means anything before its flag is set,
  // and a message is the whole word (GRPR-SPIS-113).
  always_ff @(posedge HCLK) begin
    if (byte_done && host_write && in_inbox)
      inbox[host_addr[1:0]] <= rx_byte;
    for (int b = 0; b < 4; b++)
      if (reg_wr && (addr_r == ADDR_OUTBOX) && lanes_r[b])
        outbox[b] <= HWDATA[8*b +: 8];
  end

  always_comb begin
    tx_byte = '0;
    if (!have_cmd || (!host_write && (host_addr == 4'h0)))
      tx_byte = {4'hA, event_r[EV_OVERWRITTEN], event_r[EV_DOORBELL],
                 event_r[EV_HOST_WROTE], reply_ready};
    else if (!host_write && in_outbox)
      tx_byte = outbox[host_addr[1:0]];
  end

  // MISO only moves on a falling SCK; between transactions it holds STATUS[7],
  // ready for the first rising edge.
  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (~HRESETn)               spi_s_miso_o <= 1'b0;
    else if (!busy)             spi_s_miso_o <= 1'b1;
    else if (sck_fall)          spi_s_miso_o <= tx_byte[~bit_cnt];
  end

  assign spi_s_miso_oe = busy;

  //--- Flags and registers ---------------------------------------------------

  always_comb begin
    event_set                 = '0;
    event_set[EV_HOST_WROTE]  = armed && spi_s_ss_i && wrote_inbox;
    event_set[EV_HOST_READ]   = armed && spi_s_ss_i && read_outbox && reply_claim;
    event_set[EV_DOORBELL]    = byte_done && host_write && (host_addr == 4'h1) && rx_byte[0];
    event_set[EV_OVERWRITTEN] = byte_done && host_write && in_inbox && event_r[EV_HOST_WROTE];
  end

  always_ff @(posedge HCLK, negedge HRESETn) begin
    if (~HRESETn) begin
      ctrl_enable <= 1'b0;
      irq_en      <= '0;
      event_r     <= '0;
      reply_ready <= 1'b0;
    end else begin
      if (reg_wr && lanes_r[0]) begin
        case (addr_r)
          ADDR_CTRL:   ctrl_enable <= HWDATA[0];
          ADDR_STATUS: event_r     <= event_r & ~HWDATA[3:0];
          ADDR_IRQ_EN: irq_en      <= HWDATA[3:0];
          default: ;
        endcase
      end

      if (event_set[EV_HOST_READ]) reply_ready <= 1'b0;
      if (outbox_wr) reply_ready <= 1'b1;

      // An event in the same cycle as its clear wins
      for (int e = 0; e < 4; e++)
        if (event_set[e]) event_r[e] <= 1'b1;
    end
  end

  assign spi_s_attn_o = reply_ready;
  assign irq          = |(event_r & irq_en);

endmodule
