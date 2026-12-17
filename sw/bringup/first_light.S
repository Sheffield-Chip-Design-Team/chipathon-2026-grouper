// First program for the bench. Load it with the ROM bootloader:
//
//   sw/bringup/build.sh
//   python sw/scripts/load_fw.py --port /dev/ttyUSB0 --baud <f_clk/520> sw/bringup/build/first_light.bin
//
// It runs from RAM after the bank switch and uses the UART exactly as the
// bootloader left it (a CPU-only reset keeps the peripherals' state).
//   1. prints "UP\r\n";
//   2. drives every GPIO pad as an output: gpio_n = bit n+5 of mcycle, so pad n
//      toggles every 2^(n+5) clocks and has frequency f_clk / 2^(n+6).
//      gpio_0 is f_clk/64 (156.25 kHz at 10 MHz): a frequency counter on it
//      reads the core clock. gpio_19 is f_clk/2^25, about 0.3 Hz: an LED blinks.
//   3. echoes every byte received on uart_rx.
// No stack, no RAM data, no interrupts: it needs only fetch from RAM, the UART
// and the GPIO block.
#define UART_ST   0x80003004
#define UART_TX   0x80003008
#define UART_RX   0x8000300c
#define GPIO_OUT  0x80004000
#define GPIO_OE   0x80004008
#define GPIO_ALT  0x8000400c

    .option norvc
    .section .text
    .globl _start
_start:
    csrw  0x320, zero           // mcountinhibit: counters come out of reset stopped
    li    s0, UART_ST
    li    a0, 'U'
    jal   putc
    li    a0, 'P'
    jal   putc
    li    a0, '\r'
    jal   putc
    li    a0, '\n'
    jal   putc

    li    s1, GPIO_OUT
    sw    zero, (GPIO_ALT - GPIO_OUT)(s1)   // all pads plain GPIO
    li    t0, 0xfffff
    sw    t0, (GPIO_OE - GPIO_OUT)(s1)      // all 20 pads outputs
loop:
    csrr  t0, mcycle
    srli  t0, t0, 5
    sw    t0, 0(s1)
    lw    t1, 0(s0)             // STATUS
    andi  t1, t1, 4             // RX_EMPTY
    bnez  t1, loop
    lw    a0, (UART_RX - UART_ST)(s0)
    jal   putc
    j     loop

putc:                           // a0 -> TXDATA once TX_FULL is clear
    lw    t1, 0(s0)
    andi  t1, t1, 2
    bnez  t1, putc
    sw    a0, (UART_TX - UART_ST)(s0)
    ret
