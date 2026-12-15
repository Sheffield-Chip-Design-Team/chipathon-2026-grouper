/* Trap handler: save the ilp32e caller-saved registers on the current stack,
 * call irq(mcause, mepc) and return. */

.balign 4
irq_vec:
    addi sp, sp, -40
    sw ra, 0(sp)
    sw t0, 4(sp)
    sw t1, 8(sp)
    sw t2, 12(sp)
    sw a0, 16(sp)
    sw a1, 20(sp)
    sw a2, 24(sp)
    sw a3, 28(sp)
    sw a4, 32(sp)
    sw a5, 36(sp)

    csrr a0, mcause
    csrr a1, mepc
    jal ra, irq

    lw ra, 0(sp)
    lw t0, 4(sp)
    lw t1, 8(sp)
    lw t2, 12(sp)
    lw a0, 16(sp)
    lw a1, 20(sp)
    lw a2, 24(sp)
    lw a3, 28(sp)
    lw a4, 32(sp)
    lw a5, 36(sp)
    addi sp, sp, 40
    mret
