// Loaded over UART by the ROM bootloader, run from RAM after the bank switch.
// Prints "OK" if every check passes, "NO<n>" with the failing check otherwise.
#define UART_TX 0x80003008
#define UART_ST 0x80003004

    .option norvc              // the trap handler skips 4-byte instructions
    .section .text
    .globl _start
_start:
    la    t0, trap
    csrw  mtvec, t0

    li    s0, '1'              // read straight after write, in the upper bank
    li    a2, 0x1ffc
    li    a3, 0x5a5a1234
    sw    a3, 0(a2)
    lw    a4, 0(a2)
    bne   a4, a3, fail

    li    s0, '2'              // the two banks are distinct
    li    a5, 0x0ffc
    li    a1, 0x11223344
    sw    a1, 0(a5)
    lw    a4, 0(a2)
    bne   a4, a3, fail

    li    s0, '3'              // byte and halfword lanes
    li    a1, 0xee
    sb    a1, 1(a2)
    li    a1, 0xbeef
    sh    a1, 2(a2)
    lw    a4, 0(a2)
    li    a1, 0xbeefee34
    bne   a4, a1, fail
    sw    a3, 0(a2)

    li    s0, '4'              // unmapped address traps as a load fault
    li    s1, 0
    li    a1, 0x90000000
    lw    a4, 0(a1)
    li    a1, 5
    bne   s1, a1, fail

    li    a0, 'O'
    call  putc
    li    a0, 'K'
    call  putc
    li    a3, 0x5a5a1234       // left in a3 for the debugger to read; set once,
done:                              // so a halt anywhere in the loop sees all of it
    j     done

fail:
    li    a0, 'N'
    call  putc
    li    a0, 'O'
    call  putc
    mv    a0, s0
    call  putc
    j     done

putc:
    li    t0, UART_ST
1:  lw    t1, 0(t0)
    andi  t1, t1, 2            // tx_full
    bnez  t1, 1b
    li    t0, UART_TX
    sw    a0, 0(t0)
    ret

    .balign 4
trap:
    csrr  s1, mcause
    csrr  t0, mepc
    addi  t0, t0, 4
    csrw  mepc, t0
    mret
