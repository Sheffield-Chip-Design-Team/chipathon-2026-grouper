// Reset and trap entry for Hazard3 (RV32EMC), machine mode only.

#define MIE_MEIE    0x800       // mie: external interrupts
#define MSTATUS_MIE 0x8

.section .reset.text, "ax"
.global reset_vec
.global irq

reset_vec:
    .cfi_startproc
    .cfi_undefined ra
    .option push
    .option norelax
    la gp, __global_pointer$
    // Not relaxed either: relaxation can turn this into a gp-relative addi
    // and then shrink the code below it, moving gp out of reach of _estack
    // ("relocation truncated to fit: R_RISCV_GPREL_I against _estack").
    la sp, _estack
    .option pop
    add s0, sp, zero

    la t0, irq_vec
    csrw mtvec, t0          // direct mode: every trap enters irq_vec
    csrw mcountinhibit, zero // Hazard3 resets with cycle/instret stopped
    li t0, MIE_MEIE
    csrw mie, t0            // every source stays off until set_irq_mask()
    csrsi mstatus, MSTATUS_MIE

    jal zero, ResetHandler
    .cfi_endproc

#include "irq_vec_rv32e.S"
