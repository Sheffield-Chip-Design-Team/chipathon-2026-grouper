module clk_gate (
  input  logic clk_i,
  input  logic enable,
  output logic clk_o
);

`ifdef FPGA

  BUFGCE u_clk_buf (
		.I (clk_i),
		.CE (enable),
		.O (clk_o)
	);

`elsif GF180_ICG

  // LibreLane only (set in librelane/classic/config_ace.yaml): the PDK's
  // integrated clock gate. Built from the behavioural latch + AND below, the
  // gate synthesises to latq_1 + nand2_4 + an inverter, and the resizer clones
  // that inverter once per sink (981 x inv_8 in dev's final/), so most of the
  // SoC clock is never a CTS tree. As a real ICG cell the gated net is one
  // clock net CTS can build on (with pnr_ace.sh's -clk_nets patch).
  gf180mcu_fd_sc_mcu7t5v0__icgtp_4 u_icg (
    .CLK (clk_i),
    .E   (enable),
    .TE  (1'b0),
    .Q   (clk_o)
  );

`else

  logic latched_en;

  // Either replace this with a FPGA primative
  // Or enable inferred clock gates

  // latched_en cannot change while clock is high
  always_latch begin
    if (~clk_i) 
      latched_en = enable;
  end

  assign clk_o = clk_i & latched_en;

`endif

endmodule
