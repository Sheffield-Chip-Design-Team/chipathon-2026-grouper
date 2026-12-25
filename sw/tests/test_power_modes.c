#include <stdint.h>

#include "config.h"
#include "drivers/uart/uart.h"
#include "irq/irq.h"
#include "lib/grouper_std_lib.h"
#include "lib/gtest.h"

// Steady loads for supply-current readings (BU-812). Send a letter and read the
// meter; the load runs until the next letter arrives. 'x' ends the test.
//   i  wfi: the clock runs, the CPU waits
//   a  ALU loop          m  multiply and divide loop
//   r  RAM reads         w  RAM writes, every data bit toggling, in both banks
// Checking the UART takes a few percent of each loop.

#define RAM32 ((volatile uint32_t *)0)
#define BANK1 (0x1000u / 4)

static volatile uint32_t sink;
static uint32_t space[2];                       // bank 0: image, data

int main(void) {
    volatile uint32_t *lo = space, *hi = &RAM32[BANK1 + 0x200];   // bank 1, under the stack
    uint32_t x = 0x12345678u;
    uint8_t mode = 0;

    set_irq_mask(0xfffffff8);
    init_uart();
    g_test_begin("power_modes");
    puts("power: i a m r w, x ends");

    while (mode != 'x') {
        mode = uart_blocking_rx();
        printf("mode %c\n", mode);
        while (uart_status().s.status_tx_active) {}
        while (mode != 'x' && uart_status().s.status_rx_empty) {
            switch (mode) {
            case 'i':
                // The UART RX interrupt is pending-only: enabled in meiea with
                // mstatus.MIE clear, it ends wfi without a trap.
                __asm__ volatile("csrci mstatus, 8");
                set_irq_mask(0xfffffff8 & ~IRQ_UART_RX);
                __asm__ volatile("wfi");
                set_irq_mask(0xfffffff8);
                __asm__ volatile("csrsi mstatus, 8");
                break;
            case 'a':
                for (int i = 0; i < 200; i++) x = (x << 5 ^ x >> 3) + 0x9E3779B1u;
                break;
            case 'm':
                for (int i = 0; i < 50; i++) x = x * 0x9E3779B1u + x / 7u;
                break;
            case 'r':
                for (int i = 0; i < 100; i++) { x ^= lo[i & 1]; x ^= hi[i & 1]; }
                break;
            case 'w':
                for (int i = 0; i < 100; i++) { lo[i & 1] = -(uint32_t)(i >> 1 & 1); hi[i & 1] = -(uint32_t)(i >> 1 & 1); }
                break;
            default:
                break;
            }
        }
        sink = x;
    }
    return g_test_end();
}
