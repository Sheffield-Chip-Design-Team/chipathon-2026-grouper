// Formal CDC proof of hazard3_apb_async_bridge, the DMI data crossing between clk and jtag_tck
// in the SoC (jtag_tck -> clk_soc through the DTM's DMI bus), and, with HARDRESET
// (tasks hr_*), of the other crossing: dmihardreset_req, which resets the clk side
// of the bridge on its own.
//
// Two clocks with no relation: each may rise on any solver step, at any rate.
// The synchronisers are replaced by a model whose first stage can resolve late
// after its input changes (hazard3_sync_1bit_meta.v), so the proof covers the
// metastable case, not only a clean two-flop delay.
//
// Proved (unbounded, abc pdr, about 2 minutes), as invariants on every solver step:
//  CDC_LAUNCH_STABLE  the request register that crosses (addr, wdata, write)
//                     does not change while a transfer is outstanding
//  CDC_CAPTURE_SAFE   the destination copies it only while the source still
//                     holds its request; CDC_CAPTURE_VALUE: and it holds this transfer
//  CDC_RSP_STABLE     the destination is idle (no update to the response
//                     register) whenever the source may be copying the response
//  E2E_ONE_FOR_ONE    every source transfer makes exactly one destination transfer
//  E2E_REQ            ... with the source's address, write data and direction
//  E2E_RSP, E2E_RSP_RETURNED  and the source gets back what the destination answered
// Covers (all reached): two complete back-to-back transfers, an error response.
// Mutants caught: request dropped before the ack (step 7), response taken
// before the ack falls (step 17). Reloading the launch register mid-transfer is
// not caught, correctly: a legal APB source holds its fields, so it is a no-op.
//
// Assumed: an APB-legal source (fields held from setup until PREADY), an
// arbitrary destination (PREADY, PRDATA, PSLVERR free), inputs that change only
// after their own clock's edge. Both domains start in reset state. Without
// HARDRESET they are not reset again.
//
// HARDRESET (hr_prove: unbounded pass, abc pdr, 28 min; hr_cover): the clk-side reset is a free input, applied
// with async2sync on the step it asserts. Its length follows the RTL
// (one jtag_tck pulse of dmihardreset_req, released by hazard3_reset_sync two
// clk edges later). Unless HR_ANY_RATIO, the SoC around the bridge is assumed:
// jtag_tck no faster than clk, >= 15 jtag_tck between DMI accesses (a real
// access needs an IR scan and a 41-bit DR scan), and a debug module that never
// stalls (hazard3_dm ties dmi_pready to 1, dmi_pslverr to 0). What a reset in
// mid-transfer does (all reached by hr_cover): the clk side can run the
// interrupted access a second time (C_HR_DUP), and the jtag_tck side can finish
// it with a stale or changing response (C_HR_STALE). The debug spec allows both:
// dmihardreset abandons the outstanding access. Checked: every capture still
// sees a stable launch register (CDC_CAPTURE_SAFE); no new access starts while
// the clk side is busy (CDC_NO_OVERLAP); once the bridge is quiet, transfers
// are one-for-one and correct again (E2E_*, C_HR_RECOVER). hr_race drops the
// three SoC assumptions and fails (CDC_NO_OVERLAP): the assumptions matter.
`default_nettype none
module apb_bridge_cdc_fv #(
    parameter W_ADDR = 8,
    parameter W_DATA = 32
) (
    input wire              clk_src,
    input wire              clk_dst,
    input wire              src_psel,
    input wire              src_penable,
    input wire              src_pwrite,
    input wire [W_ADDR-1:0] src_paddr,
    input wire [W_DATA-1:0] src_pwdata,
    input wire [W_DATA-1:0] dst_prdata,
    input wire              dst_pready,
    input wire              dst_pslverr
`ifdef HARDRESET
    , input wire            hr_rst_n        // clk-side reset (dmihardreset), free
`endif
);
    wire rst_n_src = 1'b1;
`ifdef HARDRESET
    // dmihardreset: hazard3_reset_sync asserts the clk-side reset at any time and
    // releases it just after a clk_dst edge. async2sync (in the .sby) makes the
    // assertion take effect on the step it happens.
    wire rst_n_dst = hr_rst_n;
`else
    wire rst_n_dst = 1'b1;   // see the reset note below
`endif
    wire [W_DATA-1:0] src_prdata, dst_pwdata;
    wire [W_ADDR-1:0] dst_paddr;
    wire src_pready, src_pslverr, dst_psel, dst_penable, dst_pwrite;

    hazard3_apb_async_bridge #(.W_ADDR(W_ADDR), .W_DATA(W_DATA), .N_SYNC_STAGES(2)) dut (
        .clk_src(clk_src), .rst_n_src(rst_n_src), .clk_dst(clk_dst), .rst_n_dst(rst_n_dst),
        .src_psel(src_psel), .src_penable(src_penable), .src_pwrite(src_pwrite),
        .src_paddr(src_paddr), .src_pwdata(src_pwdata),
        .src_prdata(src_prdata), .src_pready(src_pready), .src_pslverr(src_pslverr),
        .dst_psel(dst_psel), .dst_penable(dst_penable), .dst_pwrite(dst_pwrite),
        .dst_paddr(dst_paddr), .dst_pwdata(dst_pwdata),
        .dst_prdata(dst_prdata), .dst_pready(dst_pready), .dst_pslverr(dst_pslverr)
    );

    // state of the reference model (declared first: the reset-state assumptions use it)
    reg p_setup, p_wait, p_done;
    reg [W_ADDR+W_DATA:0] s_held;
    reg [3:0] n_src, n_dst;
    reg [W_ADDR+W_DATA:0] exp_req;
    reg [W_DATA:0] exp_rsp;

    // ---- reset: both domains start in their reset state, then run freely.
    // The multiclock model (clk2fflogic) does not apply an async reset until a
    // clock edge, so instead of driving rst_n the proof starts every flop at its
    // reset value, which is the state an async reset leaves. The resets are
    // then held inactive. Not covered: one domain re-entering reset while the
    // other runs (in the SoC both come from HRESETn).
    // ph: 0, 1, 2, then 3 for good. clk2fflogic's edge detectors start unknown, so a
    // phantom edge can fire at step 0; the clocks are held low for steps 0-2
    // and the reset state is stated at steps 1 and 2, after any such edge.
    wire [1:0] ph;
    wire [63:0] u_ph_q;
    fv_gdelay u_ph (.d(64'(ph == 2'd3 ? ph : ph + 2'd1)), .q(u_ph_q));
    assign ph = u_ph_q[2-1:0];
    wire init = (ph != 2'd3);
    always @(*) begin
        if (ph != 2'd3) assume(!clk_src && !clk_dst);
        if (ph == 2'd1 || ph == 2'd2) begin
            assume(!dut.src_req && !dut.src_waiting_for_downstream && dut.src_pready_r && dut.src_prdata_pslverr == 0);
            assume(dut.sync_ack.sync_flops == 0 && !dut.sync_ack.i_prev && !dut.src_ack);
            assume(!dut.dst_ack && !dut.dst_psel_r && !dut.dst_penable_r && dut.dst_paddr_pwdata_pwrite == 0);
            assume(dut.sync_req.sync_flops == 0 && !dut.sync_req.i_prev && !dut.dst_req);
            assume(n_src == 0 && n_dst == 0 && !p_setup && !p_wait && !p_done);
            assume(!src_psel && !src_penable);
        end
    end

    // ---- clock edges seen on the global (solver) step, and inputs that change
    // only on the step after their own clock's rising edge, so they are settled
    // well before the next edge samples them
    wire csq, cdq, src_edge_q, dst_edge_q;
    wire src_edge = clk_src && !csq;
    wire dst_edge = clk_dst && !cdq;
    wire [63:0] u_edges_q;
    fv_gdelay u_edges (.d(64'({clk_src, clk_dst, src_edge, dst_edge})), .q(u_edges_q));
    assign {csq, cdq, src_edge_q, dst_edge_q} = u_edges_q[4-1:0];
    wire [W_ADDR+W_DATA+2:0] src_in_q;
    wire [W_DATA+1:0] dst_in_q;
    wire [63:0] u_src_in_q;
    fv_gdelay u_src_in (.d(64'({src_psel, src_penable, src_pwrite, src_paddr, src_pwdata})), .q(u_src_in_q));
    assign src_in_q = u_src_in_q[W_ADDR+W_DATA+3-1:0];
    wire [63:0] u_dst_in_q;
    fv_gdelay u_dst_in (.d(64'({dst_prdata, dst_pready, dst_pslverr})), .q(u_dst_in_q));
    assign dst_in_q = u_dst_in_q[W_DATA+2-1:0];
`ifdef HARDRESET
    wire dut_wait_pre;
    wire [63:0] u_wp_q;
    fv_gdelay u_wp (.d(64'(dut.src_waiting_for_downstream)), .q(u_wp_q));
    assign dut_wait_pre = u_wp_q[0];
    wire hr_q;
    wire [63:0] u_hr_q;
    fv_gdelay u_hr (.d(64'(hr_rst_n)), .q(u_hr_q));
    assign hr_q = u_hr_q[0];
    // Reset length as in the SoC: dmihardreset_req is a one-jtag_tck pulse, and
    // hazard3_reset_sync asserts at once and releases two clk edges after it ends.
    // So: assert just after a src edge; release just after a dst edge, once a
    // further src edge and then two dst edges have passed.
    reg hr_src_seen;
    reg [1:0] hr_dst_n;
    wire hr_src_seen_q;
    wire [1:0] hr_dst_n_q;
    wire [63:0] u_hrlen_q;
    fv_gdelay u_hrlen (.d(64'({hr_src_seen, hr_dst_n})), .q(u_hrlen_q));
    assign {hr_src_seen_q, hr_dst_n_q} = u_hrlen_q[2:0];
    always @(*) begin
        hr_src_seen = hr_q ? 1'b0 : (hr_src_seen_q || src_edge);
        hr_dst_n    = hr_q ? 2'd0 : (hr_src_seen_q && dst_edge && hr_dst_n_q != 2'd3) ? hr_dst_n_q + 2'd1 : hr_dst_n_q;
        if (init) assume(hr_rst_n);
        else begin
            if (!hr_rst_n && hr_q) assume(src_edge_q);                       // assert after a tck edge
            if (hr_rst_n && !hr_q) assume(dst_edge_q && hr_dst_n_q >= 2'd2); // release
        end
    end
`ifndef HR_ANY_RATIO
    // The SoC around the bridge (the default for the hr_* tasks; HR_ANY_RATIO drops it):
    //  - jtag_tck is no faster than clk: no two jtag_tck edges without a clk edge;
    //  - the DTM needs a whole DR scan (>= 41 jtag_tck cycles) between DMI
    //    accesses; 15 are assumed;
    //  - the debug module never stalls (hazard3_dm ties dmi_pready to 1).
    // Without them a reset in mid-transfer lets the clk side capture the request
    // register while the source reloads it (task hr_race shows the trace).
    wire dst_seen_q;
    wire [3:0] gap_q;
    wire [63:0] u_ratio_q;
    reg dst_seen;
    reg [3:0] gap;
    fv_gdelay u_ratio (.d(64'({dst_seen, gap})), .q(u_ratio_q));
    assign {dst_seen_q, gap_q} = u_ratio_q[4:0];
    always @(*) begin
        dst_seen = init ? 1'b1 : dst_edge ? 1'b1 : src_edge ? 1'b0 : dst_seen_q;
        gap = init ? 4'd15 : dut.src_waiting_for_downstream ? 4'd0
            : (src_edge && gap_q != 4'd15) ? gap_q + 4'd1 : gap_q;
        if (!init && src_edge) assume(dst_seen_q || dst_edge);
        assume(dst_pready && !dst_pslverr);   // hazard3_dm: dmi_pready = 1, dmi_pslverr = 0
        if (!init && src_edge && src_psel && !src_penable && !dut_wait_pre) assume(gap_q == 4'd15);
    end
`endif
`endif
    always @(*) if (!init) begin
        if (!src_edge_q) assume({src_psel, src_penable, src_pwrite, src_paddr, src_pwdata} == src_in_q);
        if (!dst_edge_q) assume({dst_prdata, dst_pready, dst_pslverr} == dst_in_q);
    end

    // ---- APB-legal source. p_* (flops on clk_src) hold what the previous edge saw;
    // the rules are stated at each edge on the values that edge samples.
    always @(posedge clk_src) begin
        p_setup <= src_psel && !src_penable;
        p_wait  <= src_psel && src_penable && !src_pready;
        p_done  <= src_psel && src_penable && src_pready;
        if (src_psel && !src_penable) s_held <= {src_paddr, src_pwdata, src_pwrite};
    end
    // A flop in this model takes its new value on the same solver step as its
    // clock edge, so the rules use the values from the step before (pre-edge).
    wire pq_setup, pq_wait;
    wire [W_ADDR+W_DATA:0] sq_held;
    wire [63:0] u_pq_q;
    fv_gdelay u_pq (.d(64'({p_setup, p_wait, s_held})), .q(u_pq_q));
    assign {pq_setup, pq_wait, sq_held} = u_pq_q[W_ADDR+W_DATA+3-1:0];
    always @(*) if (!init && src_edge) begin
        if (src_penable) assume(src_psel);
        if (pq_setup || pq_wait) assume(src_psel && src_penable && {src_paddr, src_pwdata, src_pwrite} == sq_held);
        if (!pq_setup && !pq_wait) assume(!src_penable);
    end

    // ---- reference counters and expected values
    always @(posedge clk_src)
        if (rst_n_src && src_psel && !src_penable && !dut.src_waiting_for_downstream) begin
            n_src <= n_src + 4'd1;
            exp_req <= {src_paddr, src_pwdata, src_pwrite};
        end
    always @(posedge clk_dst) begin
        if (rst_n_dst && dst_psel && !dst_penable) n_dst <= n_dst + 4'd1;
        if (rst_n_dst && dst_penable && dst_pready) exp_rsp <= {dst_prdata, dst_pslverr};
    end

    // ---- after a clk-side reset. The interrupted transfer may be done twice or
    // answered with a stale response (the debug spec lets dmihardreset drop
    // outstanding transactions), so the end-to-end checks pause from the reset
    // until the bridge is quiet again (nothing outstanding on either side), and
    // the counters are resynchronised then. The CDC checks never pause.
`ifdef HARDRESET
    wire quiet = !dut.src_waiting_for_downstream && !dut.src_req && !dut.src_ack &&
                 dut.sync_ack.sync_flops == 0 && !dut.dst_req && !dut.dst_ack &&
                 dut.sync_req.sync_flops == 0 && !dut.dst_psel_r &&
                 // no change still pending in a synchroniser's first stage
                 !dut.sync_req.i_prev && !dut.sync_ack.i_prev;
    reg hr_dirty, rsp_dirty, saw_hr;
    reg [3:0] off;                      // n_src - n_dst taken when the bridge went quiet
    wire [1:0] dirty_q;
    wire [3:0] off_q;
    wire [63:0] u_dirty_q;
    wire saw_hr_q, wait_pre;
    fv_gdelay u_dirty (.d(64'({dut.src_waiting_for_downstream, saw_hr, off, hr_dirty, rsp_dirty})), .q(u_dirty_q));
    assign {wait_pre, saw_hr_q, off_q, dirty_q} = u_dirty_q[7:0];
    // a new source transfer starts at this edge (flops already show the post-edge
    // value on the edge's step, so the waiting flag is taken from the step before)
    wire launch = src_edge && src_psel && !src_penable && !wait_pre;
    // epoch flags, on the global step (fv_gdelay is the only global-step flop)
    always @(*) begin
        hr_dirty  = !init && (!hr_rst_n || (dirty_q[1] && !quiet));
        // the transfer now in flight (or last completed) met a reset
        rsp_dirty = !init && (!hr_rst_n || (launch ? hr_dirty : dirty_q[0]));
        saw_hr    = !init && (!hr_rst_n || saw_hr_q);
        off       = init ? 4'd0 : (dirty_q[1] && quiet) ? n_src - n_dst : off_q;
    end
    wire clean = !hr_dirty;
    wire rsp_clean = !rsp_dirty;
`else
    wire clean = 1'b1, rsp_clean = 1'b1;
    wire [3:0] off = 4'd0;
`endif

    // ---- properties, checked on every solver step once running
    wire [W_ADDR+W_DATA:0] launch_q;
    wire waiting_q;
    wire [63:0] u_launch_q;
    fv_gdelay u_launch (.d(64'({dut.src_paddr_pwdata_pwrite, dut.src_waiting_for_downstream})), .q(u_launch_q));
    assign {launch_q, waiting_q} = u_launch_q[W_ADDR+W_DATA+2-1:0];
    // clk_dst edges since the launch register last changed (saturating)
    reg [1:0] launch_age;
    wire [1:0] launch_age_q;
    wire [63:0] u_age_q;
    fv_gdelay u_age (.d(64'(launch_age)), .q(u_age_q));
    assign launch_age_q = u_age_q[1:0];
    always @(*)
        launch_age = init ? 2'd3 : (dut.src_paddr_pwdata_pwrite != launch_q) ? 2'd0
                   : (dst_edge && launch_age_q != 2'd3) ? launch_age_q + 2'd1 : launch_age_q;
    always @(*) if (!init) begin
        if (waiting_q && dut.src_waiting_for_downstream)
            CDC_LAUNCH_STABLE: assert(dut.src_paddr_pwdata_pwrite == launch_q);
`ifndef HARDRESET
        if (dut.dst_req && !dut.dst_ack) begin
            CDC_CAPTURE_SAFE: assert(dut.src_req && dut.src_waiting_for_downstream);
            CDC_CAPTURE_VALUE: assert(dut.src_paddr_pwdata_pwrite == exp_req);
        end
`else
        // After a clk-side reset the clk side can capture the interrupted request
        // a second time (a duplicate), even after the source has dropped src_req
        // or finished. What must hold for any capture to be clean: the launch
        // register has not changed for a whole clk_dst period before the
        // capturing edge. CDC_NO_OVERLAP keeps the next access from starting
        // until the duplicate is over.
        if (dut.dst_req && !dut.dst_ack)
            CDC_CAPTURE_SAFE: assert(launch_age != 2'd0);
        // A new source transfer never starts while the clk side is still busy
        // (with the duplicate of an interrupted one, say).
        if (launch)
            CDC_NO_OVERLAP: assert(!dut.dst_req && !dut.dst_ack && !dut.dst_psel_r && dut.sync_req.sync_flops == 0 && !dut.sync_req.i_prev);
        if (dut.dst_req && !dut.dst_ack && clean)
            CDC_CAPTURE_VALUE: assert(dut.src_paddr_pwdata_pwrite == exp_req);
`endif
        if (dut.src_waiting_for_downstream && !dut.src_req && !dut.src_ack) begin
            // (after a clk-side reset, not for the interrupted transfer: its
            // response is undefined, see the reset note)
            if (rsp_clean) CDC_RSP_STABLE: assert(!dut.dst_ack && !dut.dst_psel_r);
            if (rsp_clean) E2E_RSP: assert(dut.dst_prdata_pslverr == exp_rsp);
        end
        if (dst_psel && !dst_penable && clean) begin
            E2E_ONE_FOR_ONE: assert(n_dst + off + 4'd1 == n_src);
            E2E_REQ: assert({dst_paddr, dst_pwdata, dst_pwrite} == exp_req);
        end
        if (!dut.src_waiting_for_downstream && n_src != 4'd0 && rsp_clean)
            E2E_RSP_RETURNED: assert({src_prdata, src_pslverr} == exp_rsp);
    end

    // ---- reachability
    always @(*) if (!init) begin
        C_SRC_EDGE: cover(src_edge);
        C_DST_EDGE: cover(dst_edge);
        C_PSEL: cover(src_edge && src_psel);
        C_PSEL_ANY: cover(src_psel);
        C_EDGEQ: cover(src_edge_q);
        C_REQ: cover(dut.src_req);
        C_DST_REQ: cover(dut.dst_req);
        C_DST_PSEL: cover(dst_psel);
        C_ONE: cover(n_src == 4'd1 && !dut.src_waiting_for_downstream);
        C_TWO: cover(n_src == 4'd2 && !dut.src_waiting_for_downstream && n_dst == 4'd2);
        cover(n_src == 4'd1 && !dut.src_waiting_for_downstream && src_pslverr);
    end
`ifdef HARDRESET
    // what a clk-side reset in mid-transfer can do, and that the bridge recovers
    always @(*) if (!init) begin
        C_HR_MID: cover(!hr_rst_n && dut.src_waiting_for_downstream);
        // the core side ran the interrupted transfer a second time
        C_HR_DUP: cover(hr_dirty && dst_psel && !dst_penable && n_dst + off == n_src);
        // the source completed the interrupted transfer with a stale response
        C_HR_STALE: cover(rsp_dirty && !dut.src_waiting_for_downstream && n_src != 4'd0
                          && {src_prdata, src_pslverr} != exp_rsp);
        // a transfer launched after a reset completes cleanly
        C_HR_RECOVER: cover(saw_hr && hr_rst_n && rsp_clean && n_src != 4'd0 && !dut.src_waiting_for_downstream
                            && {src_prdata, src_pslverr} == exp_rsp && dut.src_pready_r);
    end
`endif
endmodule
`default_nettype wire
