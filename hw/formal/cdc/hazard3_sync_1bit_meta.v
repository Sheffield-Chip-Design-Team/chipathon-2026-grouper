// Formal model of hazard3_sync_1bit with metastability (used instead of the RTL
// synchroniser by hw/formal/cdc/apb_bridge_cdc.sby).
//
// The first stage can resolve either way when its input changed since the
// previous clock edge: it captures the new value or the old one, chosen freely
// by the solver. The new value then arrives one cycle late, which is what a
// metastable first stage can do in silicon. Later stages are plain flops, as
// in the RTL. Port list and parameter match the RTL module.
`default_nettype none
module hazard3_sync_1bit #(
	parameter N_STAGES = 2
) (
	input wire clk,
	input wire rst_n,
	input wire i,
	output wire o
);
	reg [N_STAGES-1:0] sync_flops;
	reg i_prev;
	(* anyseq *) reg pick_old;
	always @ (posedge clk or negedge rst_n)
		if (!rst_n) begin
			sync_flops <= {N_STAGES{1'b0}};
			i_prev <= 1'b0;
		end else begin
			sync_flops <= {sync_flops[N_STAGES-2:0], (i != i_prev && pick_old) ? i_prev : i};
			i_prev <= i;
		end
	assign o = sync_flops[N_STAGES-1];
endmodule
`default_nettype wire
