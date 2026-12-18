// Replaces sw/src/irq/irq.c in the raycaster images: no interrupts, and a trap
// report without printf (which would cost 1.2 KiB of the 8).
#include <stdint.h>
#include "uart.h"

void irq(uint32_t mcause, uint32_t mepc) {
    uint32_t v[2] = { mcause, mepc };
    uart_tx('\n'); uart_tx('X');
    for (int k = 0; k < 2; k++)
        for (int i = 28; i >= 0; i -= 4) uart_tx("0123456789abcdef"[(v[k] >> i) & 15]);
    uart_tx('\n');
    for (;;) {}
}
