#!/usr/bin/env python3
"""Make Hazard3's riscv-formal wrapper build the CPU the way cpu_ss.sv does.

    make_wrapper.py <upstream hazard3_rvfi_wrapper.v> <out.v>

Hazard3 ships a riscv-formal testbench (ip/hazard3/test/formal/riscv-formal/tb)
for its own reference configuration: RV32I + Zb*/Zcb/Zifencei, no debug, one
IRQ, fast multiplier. GrouperSoC builds a different CPU (hw/rtl/cpu_ss.sv):

    EXTENSION_E=1  no Zb*/Zcb/Zifencei/Xh3bextm  EXTENSION_XH3IRQ=1
    DEBUG_SUPPORT=1  BREAKPOINT_TRIGGERS=2  NUM_IRQS=7
    MUL_FAST/MULH_FAST=0  MULDIV_UNROLL=1  (Hazard3 defaults)

This copies the upstream wrapper and rewrites its parameter list to those
values, so riscv-formal checks the CPU that tapes out. Every substitution must
match exactly once, so an upstream change to the wrapper stops the script
instead of silently checking the reference configuration.

It also adds, at the end of the wrapper:

  * The debug-module side of DEBUG_SUPPORT tied idle (no halt requests, no
    program-buffer instructions). riscv-formal has no model of debug mode.
  * No access to the trigger CSRs (0x7a0-0x7af): an armed breakpoint traps a
    later instruction, which riscv-formal does not model.
  * RV32E: riscv-formal has no RV32E instruction set, so the rv32imc checks
    run with instructions restricted to x0-x15. Under GROUPER_ETRAP the
    restriction becomes a check instead: an instruction that names x16-x31
    must retire as a trap, which is what RV32E requires of the core.
"""
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src).read()

PARAMS = {
    "EXTENSION_E": "1",
    "EXTENSION_ZBA": "0",
    "EXTENSION_ZBB": "0",
    "EXTENSION_ZBC": "0",
    "EXTENSION_ZBKB": "0",
    "EXTENSION_ZBKX": "0",
    "EXTENSION_ZBS": "0",
    "EXTENSION_ZCB": "0",
    "EXTENSION_ZIFENCEI": "0",
    "EXTENSION_XH3BEXTM": "0",
    "EXTENSION_XH3IRQ": "1",
    "DEBUG_SUPPORT": "1",
    "NUM_IRQS": "7",
    "MUL_FAST": "0",
    "MULH_FAST": "0",
    "MULDIV_UNROLL": "1",
}


def sub_once(pattern, repl, s, what):
    new, n = re.subn(pattern, repl, s, flags=re.M)
    if n != 1:
        sys.exit(f"make_wrapper.py: expected one match for {what}, found {n}")
    return new


for name, val in PARAMS.items():
    text = sub_once(rf"^(\s*\.{name}\s*\()[^)]*(\))", rf"\g<1>{val}\g<2>", text, name)

# Grouper sets BREAKPOINT_TRIGGERS; the upstream list does not mention it.
text = sub_once(r"^(\s*)(\.DEBUG_SUPPORT\s*\(1\),.*)$",
                r"\1\2\n\1.BREAKPOINT_TRIGGERS (2),", text, "BREAKPOINT_TRIGGERS")

# Seven IRQ inputs.
text = sub_once(r"^\(\* keep \*\) `rvformal_rand_reg irq;",
                "(* keep *) `rvformal_rand_reg [6:0] irq;", text, "irq width")

EXTRA = r"""
// ----------------------------------------------------------------------------
// GrouperSoC additions (hw/formal/cpu/hazard3/make_wrapper.py)
// ----------------------------------------------------------------------------

// Debug module side tied idle: riscv-formal has no model of debug mode.
assign dbg_req_halt          = 1'b0;
assign dbg_req_halt_on_reset = 1'b0;
assign dbg_req_resume        = 1'b0;
assign dbg_data0_rdata       = 32'h0;
assign dbg_instr_data        = 32'h0;
assign dbg_instr_data_vld    = 1'b0;

// 1 when every register field this instruction uses names x0-x15.
function automatic rv32e_regs_ok(input [31:0] i);
	reg ok;
	begin
		ok = 1'b1;
		if (i[1:0] == 2'b11) begin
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
					ok = i[14:12] == 3'b000 || (!i[11] && (i[14] || !i[19]));
				default: ok = 1'b1;
			endcase
		end else begin
			// Compressed: 3-bit fields always name x8-x15.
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

// Trigger CSRs (0x7a0-0x7af): BREAKPOINT_TRIGGERS=2 lets M-mode code arm a
// breakpoint that turns a later instruction into a trap, which riscv-formal
// does not model. Only a debugger uses them; firmware never does.
wire is_trigger_csr = rvfi_insn[1:0] == 2'b11 && rvfi_insn[6:0] == 7'b1110011 &&
                      rvfi_insn[14:12] != 3'b000 && rvfi_insn[31:24] == 8'h7a;

always @* begin
	if (!reset && rvfi_valid) begin
		assume(!is_trigger_csr);
`ifdef GROUPER_ETRAP
		if (!rv32e_regs_ok(rvfi_insn[31:0])) assert(rvfi_trap);
`else
		assume(rv32e_regs_ok(rvfi_insn[31:0]));
`endif
	end
end

// Liveness without interrupts (checks_live.cfg). Interrupt entry aborts an
// in-flight divide, which restarts from scratch; with MULDIV_UNROLL=1 that is
// ~34 cycles, so interrupts arriving faster than that stop anything retiring.
// That is a property of the core under an interrupt storm, not a hang, and
// Grouper's only interrupts are the UART's. The main configs keep them free.
`ifdef GROUPER_NO_IRQ
always @* assume(!irq && !soft_irq && !timer_irq);
`endif
"""

text = sub_once(r"^endmodule\s*$", EXTRA + "\nendmodule\n", text, "endmodule")
open(dst, "w").write(text)
