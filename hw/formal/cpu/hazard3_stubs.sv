// Free-running stand-ins for the Hazard3 blocks cpu_ss instantiates, so the
// cpu_ss harness (cpu_ss_fv.sv) checks cpu_ss's own logic against every
// behaviour the real blocks could show, not just the ones Hazard3 happens to
// produce.
//
// Every output is left undriven, and cpu_ss.sby turns undriven nets into
// free inputs (setundef -undriven -anyseq): the solver picks them each cycle. The harness then
// narrows the CPU's bus outputs to a legal AHB-Lite manager (ahb_lite_pc with
// the manager rules assumed). Hazard3's own bus compliance against those same
// rules is Hazard3's formal (ip/hazard3/test/formal/bus_compliance_1port), so
// the two together cover the real CPU.
//
// The debug module's resets (sys_reset_req, hart_reset_req) stay free: a
// debugger can reset the hart at any cycle.

`default_nettype none

module hazard3_cpu_1port #(
  parameter EXTENSION_A = 1, parameter EXTENSION_C = 1, parameter EXTENSION_E = 0,
  parameter EXTENSION_M = 1, parameter CSR_COUNTER = 0, parameter EXTENSION_XH3IRQ = 0,
  parameter DEBUG_SUPPORT = 0, parameter BREAKPOINT_TRIGGERS = 0, parameter NUM_IRQS = 1,
  parameter W_ADDR = 32, parameter W_DATA = 32
) (
  input  wire               clk,
  input  wire               clk_always_on,
  input  wire               rst_n,
  output wire               pwrup_req,
  input  wire               pwrup_ack,
  output wire               clk_en,
  output wire               unblock_out,
  input  wire               unblock_in,
  output wire [W_ADDR-1:0]  haddr,
  output wire               hwrite,
  output wire [1:0]         htrans,
  output wire [2:0]         hsize,
  output wire [2:0]         hburst,
  output wire [3:0]         hprot,
  output wire               hmastlock,
  output wire [7:0]         hmaster,
  output wire               hexcl,
  input  wire               hready,
  input  wire               hresp,
  input  wire               hexokay,
  output wire [W_DATA-1:0]  hwdata,
  input  wire [W_DATA-1:0]  hrdata,
  output wire               fence_i_vld,
  output wire               fence_d_vld,
  input  wire               fence_rdy,
  input  wire               dbg_req_halt,
  input  wire               dbg_req_halt_on_reset,
  input  wire               dbg_req_resume,
  output wire               dbg_halted,
  output wire               dbg_running,
  input  wire [W_DATA-1:0]  dbg_data0_rdata,
  output wire [W_DATA-1:0]  dbg_data0_wdata,
  output wire               dbg_data0_wen,
  input  wire [W_DATA-1:0]  dbg_instr_data,
  input  wire               dbg_instr_data_vld,
  output wire               dbg_instr_data_rdy,
  output wire               dbg_instr_caught_exception,
  output wire               dbg_instr_caught_ebreak,
  input  wire [W_ADDR-1:0]  dbg_sbus_addr,
  input  wire               dbg_sbus_write,
  input  wire [1:0]         dbg_sbus_size,
  input  wire               dbg_sbus_vld,
  output wire               dbg_sbus_rdy,
  output wire               dbg_sbus_err,
  input  wire [W_DATA-1:0]  dbg_sbus_wdata,
  output wire [W_DATA-1:0]  dbg_sbus_rdata,
  input  wire [W_DATA-1:0]  mhartid_val,
  input  wire [3:0]         eco_version,
  input  wire [NUM_IRQS-1:0] irq,
  input  wire               soft_irq,
  input  wire               timer_irq
);
endmodule

module hazard3_dm #(
  parameter N_HARTS = 1, parameter HAVE_SBA = 0, parameter XLEN = 32
) (
  input  wire                    clk,
  input  wire                    rst_n,
  input  wire                    dmi_psel,
  input  wire                    dmi_penable,
  input  wire                    dmi_pwrite,
  input  wire [8:0]              dmi_paddr,
  input  wire [31:0]             dmi_pwdata,
  output wire [31:0]             dmi_prdata,
  output wire                    dmi_pready,
  output wire                    dmi_pslverr,
  output wire                    sys_reset_req,
  input  wire                    sys_reset_done,
  output wire [N_HARTS-1:0]      hart_reset_req,
  input  wire [N_HARTS-1:0]      hart_reset_done,
  output wire [N_HARTS-1:0]      hart_req_halt,
  output wire [N_HARTS-1:0]      hart_req_halt_on_reset,
  output wire [N_HARTS-1:0]      hart_req_resume,
  input  wire [N_HARTS-1:0]      hart_halted,
  input  wire [N_HARTS-1:0]      hart_running,
  output wire [N_HARTS*XLEN-1:0] hart_data0_rdata,
  input  wire [N_HARTS*XLEN-1:0] hart_data0_wdata,
  input  wire [N_HARTS-1:0]      hart_data0_wen,
  output wire [N_HARTS*32-1:0]   hart_instr_data,
  output wire [N_HARTS-1:0]      hart_instr_data_vld,
  input  wire [N_HARTS-1:0]      hart_instr_data_rdy,
  input  wire [N_HARTS-1:0]      hart_instr_caught_exception,
  input  wire [N_HARTS-1:0]      hart_instr_caught_ebreak,
  output wire [31:0]             sbus_addr,
  output wire                    sbus_write,
  output wire [1:0]              sbus_size,
  output wire                    sbus_vld,
  input  wire                    sbus_rdy,
  input  wire                    sbus_err,
  output wire [31:0]             sbus_wdata,
  input  wire [31:0]             sbus_rdata
);
endmodule

module hazard3_jtag_dtm #(
  parameter IDCODE = 32'h0000_0001
) (
  input  wire        tck,
  input  wire        trst_n,
  input  wire        tms,
  input  wire        tdi,
  output wire        tdo,
  output wire        dmihardreset_req,
  input  wire        clk_dmi,
  input  wire        rst_n_dmi,
  output wire        dmi_psel,
  output wire        dmi_penable,
  output wire        dmi_pwrite,
  output wire [8:0]  dmi_paddr,
  output wire [31:0] dmi_pwdata,
  input  wire [31:0] dmi_prdata,
  input  wire        dmi_pready,
  input  wire        dmi_pslverr
);
endmodule

`default_nettype wire
