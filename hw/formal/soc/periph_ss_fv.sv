// SoC-level bus check of periph_ss (hw/rtl/periph_ss.sv): the real
// interconnect with the real UART, GPIO/io_ss, QSPI and SPI master behind it,
// exactly as digital_ss builds them.
//
// The CPU port is driven by any legal AHB-Lite manager (ahb_lite_pc, manager
// rules assumed). cpu_ss is proven to be such a manager on its peripheral
// port (hw/formal/cpu, task no_reset), so this covers what the CPU can issue.
// CPU_SS_MANAGER narrows the manager to what cpu_ss forwards from Hazard3
// (IDLE/NONSEQ singles, no lock). Checked:
//   - the response periph_ss returns to the CPU (ERRS, proven);
//   - every peripheral's own response on its slot (ERRS, proven): each block
//     is AHB-Lite compliant inside the fabric, with its real HREADYIN/HSEL;
//   - RECS_MAX_WAIT on the CPU port: no access stalls the bus for more than
//     FV_MAX_WAIT cycles (bounded by the run depth).
//
// The external-peripheral port is tied off as grouper_soc_top ties it
// (HREADY=1, HRESP=0, HRDATA=0). Pads (uart_rx, gpio_in) are free.
//
// UART and SPI master clock part of their logic through clk_gate (a latch
// and an AND without GF180_ICG), so this runs in multiclock mode with HCLK
// from fv_clk.v; one clock cycle is two solver steps.

`default_nettype none

module periph_ss_fv (
  input wire        HRESETn,
  input wire [31:0] HADDR,
  input wire [2:0]  HBURST,
  input wire        HMASTLOCK,
  input wire [3:0]  HPROT,
  input wire [2:0]  HSIZE,
  input wire [1:0]  HTRANS,
  input wire [31:0] HWDATA,
  input wire        HWRITE,
  input wire        uart_rx,
  input wire [19:0] gpio_in
);

`ifndef FV_MAX_WAIT
  `define FV_MAX_WAIT 16
`endif

  wire HCLK;
  fv_clk u_clk (.clk(HCLK));

  wire [31:0] HRDATA;
  wire        HREADY, HRESP;

  periph_ss dut (
    .HCLK, .HRESETn,
    .HADDR, .HBURST, .HMASTLOCK, .HPROT, .HSIZE, .HTRANS, .HWDATA, .HWRITE,
    .HRDATA, .HREADY, .HRESP,
    .uart_rx_irq(), .uart_rx_error_irq(),
    .uart_tx(), .uart_rx,
    .gpio_in, .gpio_out(), .gpio_oe(), .gpio_cs(), .gpio_sl(), .gpio_ie(),
    .gpio_pu(), .gpio_pd(), .gpio_sync_en_n(),
    .trace_valid(1'b0), .trace_data(36'h0),
    .ext_HADDR(), .ext_HBURST(), .ext_HMASTLOCK(), .ext_HPROT(), .ext_HSIZE(),
    .ext_HTRANS(), .ext_HWDATA(), .ext_HWRITE(),
    .ext_HRDATA(8'h0), .ext_HREADY(1'b1), .ext_HRESP(1'b0)
  );

  // ---- Environment ---------------------------------------------------------

  logic init_done = 1'b0;
  always @(posedge HCLK) init_done <= 1'b1;
  always @(*) if (!init_done) assume (!HRESETn);

  // Inputs only change just after a rising edge, as a synchronous manager's
  // outputs would; reset may assert at any rising edge.
  logic [31:0] HADDR_q;  logic [2:0] HBURST_q, HSIZE_q;  logic HMASTLOCK_q, HWRITE_q;
  logic [3:0]  HPROT_q;  logic [1:0] HTRANS_q;           logic [31:0] HWDATA_q;
  logic        HRESETn_q, uart_rx_q; logic [19:0] gpio_in_q;
  always @(negedge HCLK) begin
    HADDR_q <= HADDR; HBURST_q <= HBURST; HSIZE_q <= HSIZE; HMASTLOCK_q <= HMASTLOCK;
    HWRITE_q <= HWRITE; HPROT_q <= HPROT; HTRANS_q <= HTRANS; HWDATA_q <= HWDATA;
    HRESETn_q <= HRESETn; uart_rx_q <= uart_rx; gpio_in_q <= gpio_in;
  end
  always @(*) if (!HCLK && init_done)
    assume (HADDR == HADDR_q && HBURST == HBURST_q && HSIZE == HSIZE_q &&
            HMASTLOCK == HMASTLOCK_q && HWRITE == HWRITE_q && HPROT == HPROT_q &&
            HTRANS == HTRANS_q && HWDATA == HWDATA_q && HRESETn == HRESETn_q &&
            uart_rx == uart_rx_q && gpio_in == gpio_in_q);

`ifdef CPU_SS_MANAGER
  // What cpu_ss forwards from Hazard3: single transfers, IDLE or NONSEQ.
  always @(*) assume ((HTRANS == 2'b00 || HTRANS == 2'b10) && HBURST == 3'b000 && !HMASTLOCK);
`endif

`ifdef FV_NO_SPIM_TX_OVERFLOW
  // Waiver for finding SPIM-OVF (hw/formal/README.md): no store to the SPI
  // master's TX data register, and no byte of one still draining, while its
  // TX FIFO is full.
  always @(*) assume (!dut.u_spi_m.tx_full ||
                      (!dut.u_spi_m.push_start && !(|dut.u_spi_m.push_pending)));
`endif

  // CPU port: periph_ss is the subordinate.
  ahb_lite_pc #(
    .AHBLitePC_Master  (1'b0),
    .ERRM_PropertyType (1),   // assume a legal manager
    .RECM_PropertyType (2),
    .AUXM_PropertyType (2),
    .ERRS_PropertyType (0),   // prove the response
    .RECS_PropertyType (0),   // and the wait-state bound
    .AUXS_PropertyType (2),
    .MAX_WAIT_STATES   (`FV_MAX_WAIT)
  ) u_pc_cpu (
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(1'b1),
    .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK,
    .HWDATA, .HRDATA,
    .HREADY, .HREADYOUT(HREADY), .HRESP
  );

  // Each peripheral, on its own slot: its responses are proven.
`define FV_SLAVE(NAME, P)                                                    \
  ahb_lite_pc #(                                                             \
    .AHBLitePC_Master  (1'b0),                                               \
    .ERRM_PropertyType (2),                                                  \
    .RECM_PropertyType (2),                                                  \
    .AUXM_PropertyType (2),                                                  \
    .ERRS_PropertyType (0),                                                  \
    .RECS_PropertyType (2),                                                  \
    .AUXS_PropertyType (2)                                                   \
  ) NAME (                                                                   \
    .HCLK, .HRESETn, .HCLKEN(1'b1), .HSELx(dut.P``_HSEL),                    \
    .HADDR(dut.P``_HADDR), .HTRANS(dut.P``_HTRANS), .HWRITE(dut.P``_HWRITE), \
    .HSIZE(dut.P``_HSIZE), .HBURST(dut.P``_HBURST), .HPROT(dut.P``_HPROT),   \
    .HMASTLOCK(dut.P``_HMASTLOCK), .HWDATA(dut.P``_HWDATA),                  \
    .HRDATA(dut.P``_HRDATA), .HREADY(dut.P``_HREADYIN),                      \
    .HREADYOUT(dut.P``_HREADYOUT), .HRESP(dut.P``_HRESP)                     \
  );

  `FV_SLAVE(u_pc_uart,  uart)
  `FV_SLAVE(u_pc_gpio,  gpio_ctrl)
  `FV_SLAVE(u_pc_qspi,  qpsi)
  `FV_SLAVE(u_pc_spi_m, spi_m)

`undef FV_SLAVE

  // ---- Covers ------------------------------------------------------------------
  always @(posedge HCLK) if (init_done && HRESETn) begin
    COVER_WAIT:  cover (u_pc_cpu.dphase && !HREADY && !HRESP);
    COVER_ERROR: cover (u_pc_cpu.dphase && !HREADY && HRESP);
    COVER_READ:  cover (u_pc_cpu.dphase && HREADY && !HRESP && dut.uart_HSEL);
  end

endmodule

`default_nettype wire
