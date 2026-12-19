// Formal harness for ahb_gpio_ctrl (hw/rtl/gpio/ahb_gpio_ctrl.sv)
//
// Two layers:
//   1. AHB-Lite protocol - hw/formal/ahb_lite_pc as a subordinate-side
//      checker: manager rules (ERRM) assumed, subordinate rules (ERRS/RECS)
//      proven.
//   2. Function - an independent model of the register block, written from
//      docs/hardware/design/blocks/GPIO Mux Specification.md and the register
//      map firmware uses (sw/src/drivers/gpio/gpio.h), checked against the
//      DUT every cycle.
//
// Every top-level input is free: the solver picks any value each cycle,
// subject to the assumptions. Reset is asserted in the first cycle and may
// reassert at any later cycle.
//
// `CPU_SS_MANAGER restricts the manager to what cpu_ss actually issues
// (hw/rtl/cpu_ss.sv: HTRANS IDLE/NONSEQ only, HBURST SINGLE, HMASTLOCK 0).
// Without it the manager is any legal AHB-Lite manager.

`default_nettype none

module ahb_gpio_ctrl_fv (
  input wire        HCLK,
  input wire        HRESETn,
  input wire        HSEL,
  input wire [31:0] HADDR,
  input wire [1:0]  HTRANS,
  input wire        HWRITE,
  input wire [2:0]  HSIZE,
  input wire [2:0]  HBURST,
  input wire [3:0]  HPROT,
  input wire        HMASTLOCK,
  input wire [31:0] HWDATA,
  input wire        HREADYIN,
  input wire [19:0] mux_io_i
);

  localparam int NUM_GPIO = 20;   // hw/rtl/io_ss.sv, 20 pads

  // Reset values: every register resets to 0 (GPIO Mux spec register map,
  // GRPR-GPIO-012). Issue #38 moved GPIO_ALTSEL/GPIO_IE to 0 to match.
  localparam logic [NUM_GPIO-1:0] EXP_RESET_ALTSEL = '0;
  localparam logic [NUM_GPIO-1:0] EXP_RESET_IE     = '0;

  // Register word offsets (sw/src/drivers/gpio/gpio.h).
  localparam logic [3:0] R_OUT = 4'h0, R_IN = 4'h1, R_OE = 4'h2, R_ALTSEL = 4'h3,
                         R_RO_MASK = 4'h4, R_SYNC_EN_N = 4'h5, R_IE = 4'h6,
                         R_PU = 4'h7, R_PD = 4'h8, R_CS = 4'h9, R_SL = 4'hA,
                         R_IRQ_EN = 4'hB, R_IRQ_POL = 4'hC, R_IRQ_STATUS = 4'hD;

  // Pads with an edge interrupt; the other bits of R_IRQ_* read 0.
  localparam logic [NUM_GPIO-1:0] IRQ_PADS = 20'hF_0000;

  // ---- DUT -----------------------------------------------------------------

  wire [31:0] HRDATA;
  wire        HREADYOUT, HRESP;
  wire [NUM_GPIO-1:0] mux_io_o, mux_alt_sel, gpio_oe, gpio_sync_en_n, gpio_ie,
              gpio_pu, gpio_pd, gpio_cs, gpio_sl;
  wire irq;

  ahb_gpio_ctrl #(.NUM_GPIO(NUM_GPIO)) dut (
    .HCLK, .HRESETn,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADYOUT, .HRESP,
    .HREADYIN, .HSEL,
    .mux_io_i, .mux_io_o, .mux_alt_sel,
    .gpio_oe, .gpio_sync_en_n, .gpio_ie, .gpio_pu, .gpio_pd, .gpio_cs, .gpio_sl,
    .irq
  );

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;

  always @(*) begin
    // Reset in the first cycle; after that it may assert again at any time
    // (GRPR-GPIO-012: asynchronous assertion, synchronous release).
    if (!init_done) assume (!HRESETn);
`ifdef CPU_SS_MANAGER
    assume (HTRANS == 2'b00 || HTRANS == 2'b10);
    assume (HBURST == 3'b000);
    assume (HMASTLOCK == 1'b0);
`endif
  end

  // AHB-Lite rules: the manager (and the HREADY mux) are assumed legal, the
  // GPIO's responses are proven legal.
  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b0),
    .ERRM_PropertyType (1),   // assume
    .RECM_PropertyType (2),   // ignore: do not narrow the manager further
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),   // check
    .RECS_PropertyType (0),   // check
    .AUXS_PropertyType (2),
    .MAX_WAIT_STATES   (1)    // GRPR-GPIO: valid accesses are zero-wait
  ) u_pc (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(HSEL),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY(HREADYIN), .HREADYOUT, .HRESP
  );

  // ---- Reference model -------------------------------------------------------

  // Byte lanes for an aligned transfer on the 32-bit bus (IHI 0033C 6.2),
  // narrowed to the implemented pads.
  function automatic logic [NUM_GPIO-1:0] pad_mask(input logic [1:0] addr, input logic [2:0] size);
    logic [31:0] bits;
    case (size)
      3'd0:    bits = 32'h0000_00ff << (8 * addr);
      3'd1:    bits = 32'h0000_ffff << (16 * addr[1]);
      default: bits = 32'hffff_ffff;
    endcase
    return bits[NUM_GPIO-1:0];
  endfunction

  // Data phase as the model sees it. IDLE and BUSY transfers are ignored
  // (IHI 0033C 3.2), so only NONSEQ/SEQ start one.
  logic        m_dp, m_dp_write;
  logic [3:0]  m_dp_reg;
  logic [NUM_GPIO-1:0] m_dp_mask;
  logic        m_dp_err;      // this write must be refused with ERROR

  logic [NUM_GPIO-1:0] m_out, m_oe, m_altsel, m_ro_mask, m_sync_en_n, m_ie,
               m_pu, m_pd, m_cs, m_sl, m_irq_en, m_irq_pol, m_irq_status, m_prev;

  // Only offsets 0x00-0x34 exist; 0x04 (GPIO_IN) is read-only.
  wire m_dp_reserved = m_dp_reg > R_IRQ_STATUS;

  function automatic logic [NUM_GPIO-1:0] merged(input logic [NUM_GPIO-1:0] old_val);
    return (HWDATA[NUM_GPIO-1:0] & m_dp_mask) | (old_val & ~m_dp_mask);
  endfunction

  always @(posedge HCLK) begin
    if (!HRESETn) begin
      m_dp        <= 1'b0;
      m_out       <= '0;  m_oe <= '0;  m_altsel <= EXP_RESET_ALTSEL;
      m_ro_mask   <= '0;  m_sync_en_n <= '0;  m_ie <= EXP_RESET_IE;
      m_pu        <= '0;  m_pd <= '0;  m_cs <= '0;  m_sl <= '0;
      m_irq_en    <= '0;  m_irq_pol <= '0;  m_irq_status <= '0;  m_prev <= '0;
    end else begin
      // A write takes effect as its data phase completes without ERROR.
      if (m_dp && m_dp_write && !m_dp_err && HREADYIN) begin
        case (m_dp_reg)
          // GPIO_OUT: bits under GPIO_RO_MASK keep their value.
          R_OUT:       m_out       <= (merged(m_out) & ~m_ro_mask) | (m_out & m_ro_mask);
          R_OE:        m_oe        <= merged(m_oe);
          R_ALTSEL:    m_altsel    <= merged(m_altsel);
          R_RO_MASK:   m_ro_mask   <= merged(m_ro_mask);
          R_SYNC_EN_N: m_sync_en_n <= merged(m_sync_en_n);
          R_IE:        m_ie        <= merged(m_ie);
          R_PU:        m_pu        <= merged(m_pu);
          R_PD:        m_pd        <= merged(m_pd);
          R_CS:        m_cs        <= merged(m_cs);
          R_SL:        m_sl        <= merged(m_sl);
          R_IRQ_EN:    m_irq_en    <= merged(m_irq_en)  & IRQ_PADS;
          R_IRQ_POL:   m_irq_pol   <= merged(m_irq_pol) & IRQ_PADS;
          default: ;
        endcase
      end

      // A pad's flag: set by its chosen edge, else cleared by writing 1.
      m_prev <= mux_io_i & IRQ_PADS;
      for (int p = 0; p < NUM_GPIO; p++)
        if (IRQ_PADS[p]) begin
          if (m_irq_pol[p] ? (m_prev[p] && !mux_io_i[p]) : (!m_prev[p] && mux_io_i[p]))
            m_irq_status[p] <= 1'b1;
          else if (m_dp && m_dp_write && m_dp_reg == R_IRQ_STATUS && m_dp_mask[p] && HWDATA[p])
            m_irq_status[p] <= 1'b0;
        end

      if (HREADYIN) begin
        m_dp       <= HSEL && HTRANS[1];
        m_dp_write <= HWRITE;
        m_dp_reg   <= HADDR[5:2];
        m_dp_mask  <= pad_mask(HADDR[1:0], HSIZE);
        m_dp_err   <= HWRITE && (HADDR[5:2] == R_IN || HADDR[5:2] > R_IRQ_STATUS);
      end
    end
  end

  // What a read of the current data phase must return.
  logic [NUM_GPIO-1:0] m_rdata;
  always @(*) begin
    case (m_dp_reg)
      R_OUT:       m_rdata = m_out;
      R_IN:        m_rdata = mux_io_i;
      R_OE:        m_rdata = m_oe;
      R_ALTSEL:    m_rdata = m_altsel;
      R_RO_MASK:   m_rdata = m_ro_mask;
      R_SYNC_EN_N: m_rdata = m_sync_en_n;
      R_IE:        m_rdata = m_ie;
      R_PU:        m_rdata = m_pu;
      R_PD:        m_rdata = m_pd;
      R_CS:        m_rdata = m_cs;
      R_SL:        m_rdata = m_sl;
      R_IRQ_EN:     m_rdata = m_irq_en;
      R_IRQ_POL:    m_rdata = m_irq_pol;
      R_IRQ_STATUS: m_rdata = m_irq_status;
      default:     m_rdata = '0;          // reserved offsets read zero
    endcase
  end

  // ---- Functional properties -------------------------------------------------

  always @(posedge HCLK) if (init_done && HRESETn) begin
    // GRPR-GPIO-012 + register map: every pad-facing register matches the
    // model, including the reset values above.
    GPIO_OUT_REG:    assert (mux_io_o       == m_out);
    GPIO_OE_REG:     assert (gpio_oe        == m_oe);
    GPIO_ALTSEL_REG: assert (mux_alt_sel    == m_altsel);
    GPIO_SYNC_REG:   assert (gpio_sync_en_n == m_sync_en_n);
    GPIO_IE_REG:     assert (gpio_ie        == m_ie);
    GPIO_PU_REG:     assert (gpio_pu        == m_pu);
    GPIO_PD_REG:     assert (gpio_pd        == m_pd);
    GPIO_CS_REG:     assert (gpio_cs        == m_cs);
    GPIO_SL_REG:     assert (gpio_sl        == m_sl);

    // The interrupt is exactly "some enabled flag is set", so it is off until
    // firmware enables a pad: m_irq_en resets to 0 and only a write sets it.
    GPIO_IRQ:        assert (irq == |(m_irq_status & m_irq_en));
    GPIO_IRQ_OFF:    assert (m_irq_en != '0 || !irq);

    // Induction invariants: tie the model to state the DUT only exposes
    // through reads, so k-induction cannot start from a state where the two
    // silently disagree. They are true by construction in a reachable state.
    INV_RO_MASK:     assert (dut.ro_mask_r == m_ro_mask);
    INV_IRQ_EN:      assert (dut.irq_en_r == m_irq_en);
    INV_IRQ_POL:     assert (dut.irq_pol_r == m_irq_pol);
    INV_IRQ_STATUS:  assert (dut.irq_status_r == m_irq_status);
    INV_IRQ_PREV:    assert (dut.in_prev_r == m_prev);
    INV_IRQ_PADS:    assert (((m_irq_en | m_irq_pol | m_irq_status | m_prev) & ~IRQ_PADS) == '0);
    INV_WRITE_EN:    assert (dut.write_enable  == (m_dp &&  m_dp_write));
    INV_READ_EN:     assert (dut.read_enable_r == (m_dp && !m_dp_write));
    if (m_dp) begin
      INV_WORD_ADDR: assert (dut.word_address_r == m_dp_reg);
      INV_LANES:     assert (dut.bit_enable[NUM_GPIO-1:0] == m_dp_mask);
    end
    INV_ERR_PHASE2:  assert (!dut.err_phase2 || (m_dp && m_dp_err));
    INV_PC_DPHASE:   assert (u_pc.dphase == m_dp);

    if (m_dp) begin
      // GRPR-GPIO-004/-010: writes to GPIO_IN or a reserved offset get
      // ERROR; every other access, and every read, is OKAY.
      GPIO_ERROR_IFF_BAD_WRITE: assert (HRESP == m_dp_err);
      // Valid accesses complete with no wait states.
      GPIO_ZERO_WAIT:           assert (m_dp_err || HREADYOUT);
      // Reads return the register, GPIO_IN the live pads, reserved zero.
      if (!m_dp_write && HREADYOUT)
        GPIO_READ_DATA:         assert (HRDATA == {{(32-NUM_GPIO){1'b0}}, m_rdata});
    end else begin
      // Outside its own data phase the GPIO block sits OKAY and ready.
      GPIO_IDLE_OKAY:           assert (HREADYOUT && !HRESP);
    end
  end

endmodule

`default_nettype wire
