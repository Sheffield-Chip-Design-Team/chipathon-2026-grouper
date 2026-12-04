// riscv-formal wrapper for GrouperSoC's picorv32
//
// Based on riscv-formal's cores/picorv32/wrapper.sv (YosysHQ). The memory
// interface is driven by the solver (any instruction stream, any data, any
// number of wait states); the core is instantiated with cpu_ss.sv's
// parameters so the checks cover the configuration that tapes out.
//
// Two restrictions, both on retired instructions and both in the style of
// the upstream wrapper's PICORV32_CSR_RESTRICT:
//
//   RV32E   riscv-formal has no RV32E instruction set, so the rv32imc checks
//           are run with instructions limited to registers x0-x15. RV32E
//           reserves encodings that name x16-x31; firmware built with
//           -march=rv32emc -mabi=ilp32e never emits them. (This picorv32
//           build does not trap them either: see hw/formal/README.md.)
//
//   custom-0  picorv32's IRQ extension (getq/setq/retirq/maskirq/waitirq/
//           timer) is not standard RISC-V and has no riscv-formal model.
//           Excluding it also keeps IRQs masked (the reset state), so the
//           irq input is tied off. checks_irq.cfg defines GROUPER_IRQ,
//           which lifts both restrictions so interrupts are exercised.

module rvfi_wrapper (
	input         clock,
	input         reset,
	`RVFI_OUTPUTS
);
	(* keep *) wire trap;

	(* keep *) `rvformal_rand_reg mem_ready;
	(* keep *) `rvformal_rand_reg [31:0] mem_rdata;

	(* keep *) wire        mem_valid;
	(* keep *) wire        mem_instr;
	(* keep *) wire [31:0] mem_addr;
	(* keep *) wire [31:0] mem_wdata;
	(* keep *) wire [3:0]  mem_wstrb;

	// Reset stretch. riscv-formal holds reset for one cycle, but
	// picorv32_pcpi_mul's instr_*/pcpi_wait registers are only cleared by
	// being reloaded each clock, so after a single reset cycle they still hold
	// the solver's arbitrary initial values and a "ghost" multiply launches
	// straight out of reset; its late pcpi_ready then completes an unrelated
	// MUL/DIV with the wrong result. Hold the core in reset 3 cycles longer.
	// In the SoC that matches every reset that starts from unknown state:
	// power-on reset is clocked for 2**CTR_WIDTH = 8 cycles by
	// reset_controller (ST_RST_EN_CLK_EN), then passes through cpu_ss's
	// cpu_rst_n flop, and a debug reset-style lock holds until UNLOCK. The
	// bank-switch reset is a single cycle, but it is taken while the CPU is
	// executing the switching store, so the multiplier is idle and its state
	// is real - unlike the arbitrary state a 1-cycle formal reset starts from.
	// Upstream's config never meets this: it uses the fast multiplier.
	reg [1:0] rst_stretch;
	always @(posedge clock)
		if (reset)                   rst_stretch <= 2'd0;
		else if (rst_stretch != 2'd3) rst_stretch <= rst_stretch + 2'd1;
	wire cpu_resetn = !reset && rst_stretch == 2'd3;

	// Parameters copied from hw/rtl/cpu_ss.sv (u_cpu). Keep in step.
	picorv32 #(
		.ENABLE_COUNTERS      (1),
		.ENABLE_COUNTERS64    (1),
		.ENABLE_REGS_16_31    (0),
		.ENABLE_REGS_DUALPORT (1),
		.LATCHED_MEM_RDATA    (0),
		.TWO_STAGE_SHIFT      (1),
		.BARREL_SHIFTER       (0),
		.TWO_CYCLE_COMPARE    (0),
		.TWO_CYCLE_ALU        (0),
		.COMPRESSED_ISA       (1),
		.CATCH_MISALIGN       (1),
		.CATCH_ILLINSN        (1),
		.ENABLE_PCPI          (0),
		.ENABLE_MUL           (1),
		.ENABLE_FAST_MUL      (0),
		.ENABLE_DIV           (1),
		.ENABLE_IRQ           (1),
		.ENABLE_IRQ_QREGS     (1),
		.ENABLE_IRQ_TIMER     (1),
		.ENABLE_TRACE         (0),
		.REGS_INIT_ZERO       (0),
		.MASKED_IRQ           (32'h 0000_0000),
		.LATCHED_IRQ          (32'h ffff_ffff),
		.PROGADDR_RESET       (32'h 0000_0000),
		.PROGADDR_IRQ         (32'h 0000_0010),
		.STACKADDR            (32'h ffff_ffff)
	) uut (
		.clk       (clock    ),
		.resetn    (cpu_resetn),
		.trap      (trap     ),

		.mem_valid (mem_valid),
		.mem_instr (mem_instr),
		.mem_ready (mem_ready),
		.mem_addr  (mem_addr ),
		.mem_wdata (mem_wdata),
		.mem_wstrb (mem_wstrb),
		.mem_rdata (mem_rdata),

		.pcpi_wr   (1'b0     ),
		.pcpi_rd   (32'h0    ),
		.pcpi_wait (1'b0     ),
		.pcpi_ready(1'b0     ),

`ifdef GROUPER_IRQ
		.irq       (irq_in   ),
`else
		.irq       (32'h0    ),
`endif

		`RVFI_CONN
	);

	// ---- Restrictions on retired instructions --------------------------------

	wire [31:0] insn = rvfi_insn[31:0];

	// 1 when every register this instruction names is x0-x15.
	function automatic rv32e_regs_ok(input [31:0] i);
		reg ok;
		begin
			ok = 1'b1;
			if (i[1:0] == 2'b11) begin
				// 32-bit encodings: which of rd/rs1/rs2 are register fields.
				case (i[6:0])
					7'b0110111, 7'b0010111, 7'b1101111:          // LUI AUIPC JAL
						ok = !i[11];
					7'b1100111, 7'b0000011, 7'b0010011:          // JALR LOAD OP-IMM
						ok = !i[11] && !i[19];
					7'b1100011, 7'b0100011:                      // BRANCH STORE
						ok = !i[19] && !i[24];
					7'b0110011:                                  // OP (incl. M)
						ok = !i[11] && !i[19] && !i[24];
					7'b1110011:                                  // SYSTEM
						// CSRRW/S/C use rs1; the I forms use it as an immediate.
						ok = !i[11] && (i[14] || !i[19]);
					default: ok = 1'b1;
				endcase
			end else begin
				// Compressed: 3-bit fields always name x8-x15; only the
				// full 5-bit fields can reach x16-x31.
				case ({i[1:0], i[15:13]})
					5'b01_000, 5'b01_010, 5'b01_011:             // C.ADDI C.LI C.LUI/ADDI16SP
						ok = !i[11];
					5'b10_000, 5'b10_010:                        // C.SLLI C.LWSP
						ok = !i[11];
					5'b10_100:                                   // C.JR/MV/EBREAK/JALR/ADD
						ok = !i[11] && !i[6];
					5'b10_110:                                   // C.SWSP
						ok = !i[6];
					default: ok = 1'b1;
				endcase
			end
			rv32e_regs_ok = ok;
		end
	endfunction

	always @* begin
		if (!reset && rvfi_valid) begin
			assume (rv32e_regs_ok(insn));
`ifndef GROUPER_IRQ
			assume (!(insn[1:0] == 2'b11 && insn[6:0] == 7'b0001011));   // custom-0
`endif
		end
	end

	// waitirq waits for an interrupt; with irq tied off it waits forever, and
	// because it never retires the custom-0 assumption above never sees it.
	// Liveness therefore excludes it at decode. Yosys has no hierarchical
	// references, so this wire is tied to picorv32's instr_waitirq after
	// flattening by checks.cfg's [script-link] (connect -set).
	(* keep *) wire waitirq_decoded;
`ifdef GROUPER_NO_WAITIRQ
	always @* if (!reset) assume (!waitirq_decoded);
`endif

`ifdef GROUPER_IRQ
	// checks_irq.cfg: any external interrupt at any time, and the custom-0
	// IRQ instructions allowed, so maskirq can unmask IRQs and the interrupt
	// entry / retirq / q-register paths are exercised.
	(* keep *) `rvformal_rand_reg [31:0] irq_in;
	always @* if (!reset) cover (rvfi_valid && rvfi_intr);

	// With ENABLE_REGS_16_31=0 the IRQ q-registers sit at register indices
	// 16-19, so RVFI reports them as x16-x19 - and interrupt entry writes q0
	// (return PC) and q1 without reporting a write at all. riscv-formal's reg
	// check models x0-x31 as plain registers, so any RVFI-reported write to
	// x16+ (setq, or a FENCE whose reserved rd field picorv32 writes - see
	// hw/formal/README.md finding 6) would later be "contradicted" by an
	// unreported q-register update. The q-registers are outside riscv-formal's
	// model; x0-x15 stay fully checked.
	always @* if (!reset && rvfi_valid) assume (!rvfi_rd_addr[4]);
`endif

`ifdef PICORV32_FAIRNESS
	reg [2:0] mem_wait = 0;
	always @(posedge clock) begin
		mem_wait <= {mem_wait, mem_valid && !mem_ready};
		assume (~mem_wait || trap);
	end
`endif
endmodule
