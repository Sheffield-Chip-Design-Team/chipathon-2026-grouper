#include <stdint.h>
#include <stdbool.h>
#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "irq.h"

// Reset / bank-switch soak payload. Runs forever: each line carries a counter
// and a checksum of RAM traffic and M-extension results, so a host can tell a
// healthy boot from a corrupted one. It is reset at random times from the host
// (bank-switch store to 0), including in the middle of a UART transfer.
static volatile uint32_t buf[64];

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();
    gpio_set_oe(0xf); // pads 0-3 -> LEDs
    for (uint32_t n = 0;; n++) {
        uint32_t x = 0x1234567u + n, sum = 0;
        for (int i = 0; i < 64; i++) { buf[i] = x; x = x * 1103515245u + 12345u; }
        for (int i = 0; i < 64; i++) sum += buf[i] ^ (uint32_t)(i * 2654435761u);
        sum += (n * 977u) / 13u + (n * 31u) % 7u;
        gpio_write(n & 0xf);
        printf("SOAK %u %08x\n", (unsigned)n, (unsigned)sum);
    }
}
