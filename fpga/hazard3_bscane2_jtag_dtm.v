// RISC-V JTAG-DTM on the Artix-7 configuration TAP (FPGA bring-up only).
//
// The standard DTMCS and DMI registers are hung on the USER3 and USER4 scan
// chains through two BSCANE2 primitives, so the Arty's on-board USB-JTAG (the
// one Vivado uses) can reach the SoC's debug module with no external wiring.
// Same idea as hazard3_ecp5_jtag_dtm.v. OpenOCD: irlen 6, dtmcs 0x22, dmi 0x23.
// The SoC's own TAP and jtag_* pins are bypassed in this build.
`default_nettype none
module hazard3_bscane2_jtag_dtm #(
    parameter DTMCS_IDLE_HINT = 3'd4,
    parameter W_PADDR         = 9,
    parameter ABITS           = W_PADDR - 2
) (
    output wire               dmihardreset_req,
    input  wire               clk_dmi,
    input  wire               rst_n_dmi,
    output wire               dmi_psel,
    output wire               dmi_penable,
    output wire               dmi_pwrite,
    output wire [W_PADDR-1:0] dmi_paddr,
    output wire [31:0]        dmi_pwdata,
    input  wire [31:0]        dmi_prdata,
    input  wire               dmi_pready,
    input  wire               dmi_pslverr
);
    localparam W_DR_SHIFT = ABITS + 32 + 2;

    wire tck_raw, tdi, tdo;
    wire cap3, sel3, shift3, upd3, rst3;
    wire cap4, sel4, shift4, upd4, rst4;

    BSCANE2 #(.JTAG_CHAIN(3)) u_bscan3 (
        .CAPTURE(cap3), .DRCK(), .RESET(rst3), .RUNTEST(), .SEL(sel3),
        .SHIFT(shift3), .TCK(tck_raw), .TDI(tdi), .TDO(tdo), .UPDATE(upd3));
    BSCANE2 #(.JTAG_CHAIN(4)) u_bscan4 (
        .CAPTURE(cap4), .DRCK(), .RESET(rst4), .RUNTEST(), .SEL(sel4),
        .SHIFT(shift4), .TCK(), .TDI(), .TDO(tdo), .UPDATE(upd4));

    wire tck;
    BUFG u_tck_buf (.I(tck_raw), .O(tck));
    wire jrst_n = ~rst3;

    wire sel       = sel3 | sel4;
    wire core_ren  = (cap3 & sel3) | (cap4 & sel4);
    wire core_wen  = (upd3 & sel3) | (upd4 & sel4);
    wire shift_en  = (shift3 & sel3) | (shift4 & sel4);

    wire [W_DR_SHIFT-1:0] core_rdata;
    reg  [W_DR_SHIFT-1:0] dr_shift;

    always @(posedge tck or negedge jrst_n) begin
        if (!jrst_n) dr_shift <= {W_DR_SHIFT{1'b0}};
        else if (core_ren) dr_shift <= core_rdata;
        else if (shift_en) begin
            dr_shift <= {tdi, dr_shift[W_DR_SHIFT-1:1]};
            if (sel3) dr_shift[31] <= tdi;      // DTMCS is 32 bits wide
        end
    end
    assign tdo = dr_shift[0];

    hazard3_jtag_dtm_core #(
        .DTMCS_IDLE_HINT (DTMCS_IDLE_HINT),
        .W_ADDR          (ABITS)
    ) u_dtm_core (
        .tck(tck), .trst_n(jrst_n),
        .clk_dmi(clk_dmi), .rst_n_dmi(rst_n_dmi),
        .dr_wen(core_wen), .dr_ren(core_ren),
        .dr_sel_dmi_ndtmcs(sel4),
        .dr_wdata(dr_shift), .dr_rdata(core_rdata),
        .dmihardreset_req(dmihardreset_req),
        .dmi_psel(dmi_psel), .dmi_penable(dmi_penable), .dmi_pwrite(dmi_pwrite),
        .dmi_paddr(dmi_paddr[W_PADDR-1:2]), .dmi_pwdata(dmi_pwdata),
        .dmi_prdata(dmi_prdata), .dmi_pready(dmi_pready), .dmi_pslverr(dmi_pslverr)
    );
    assign dmi_paddr[1:0] = 2'b00;
endmodule
`default_nettype wire
