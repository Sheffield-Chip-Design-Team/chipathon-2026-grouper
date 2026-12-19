// Formal CDC proof of hazard3_apb_async_bridge, the DMI data crossing between clk and jtag_tck
// (the other crossing, dmihardreset_req into the clk-side reset, is not covered)
// in the SoC (jtag_tck -> clk_soc through the DTM's DMI bus).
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
// after their own clock's edge. Both domains start in reset state and are not
// reset again: the multiclock model (clk2fflogic) cannot apply an async reset
// between clock edges, and in the SoC both resets come from HRESETn.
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
);
    wire rst_n_src = 1'b1, rst_n_dst = 1'b1;   // see the reset note below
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

    // ---- properties, checked on every solver step once running
    wire [W_ADDR+W_DATA:0] launch_q;
    wire waiting_q;
    wire [63:0] u_launch_q;
    fv_gdelay u_launch (.d(64'({dut.src_paddr_pwdata_pwrite, dut.src_waiting_for_downstream})), .q(u_launch_q));
    assign {launch_q, waiting_q} = u_launch_q[W_ADDR+W_DATA+2-1:0];
    always @(*) if (!init) begin
        if (waiting_q && dut.src_waiting_for_downstream)
            CDC_LAUNCH_STABLE: assert(dut.src_paddr_pwdata_pwrite == launch_q);
        if (dut.dst_req && !dut.dst_ack) begin
            CDC_CAPTURE_SAFE: assert(dut.src_req && dut.src_waiting_for_downstream);
            CDC_CAPTURE_VALUE: assert(dut.src_paddr_pwdata_pwrite == exp_req);
        end
        if (dut.src_waiting_for_downstream && !dut.src_req && !dut.src_ack) begin
            CDC_RSP_STABLE: assert(!dut.dst_ack && !dut.dst_psel_r);
            E2E_RSP: assert(dut.dst_prdata_pslverr == exp_rsp);
        end
        if (dst_psel && !dst_penable) begin
            E2E_ONE_FOR_ONE: assert(n_dst + 4'd1 == n_src);
            E2E_REQ: assert({dst_paddr, dst_pwdata, dst_pwrite} == exp_req);
        end
        if (!dut.src_waiting_for_downstream && n_src != 4'd0)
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
endmodule
`default_nettype wire
