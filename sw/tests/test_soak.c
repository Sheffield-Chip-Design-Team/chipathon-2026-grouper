#include <stdint.h>

#include "config.h"
#include "drivers/uart/uart.h"
#include "irq/irq.h"
#include "lib/grouper_std_lib.h"

// Payload for sw/bringup/soak.py, which resets the chip into the bootloader at
// random moments and loads this again. It never ends. Each line is a counter
// from 0 and a checksum over RAM traffic, multiplies and divides; golden() in
// soak.py computes the same. No pad is driven, so any fixture will do.
// From Timothy Newman's Arty soak test (branch timn/arty-fpga-emulation).

static volatile uint32_t buf[64];

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();
    for (uint32_t n = 0;; n++) {
        uint32_t x = 0x1234567u + n, sum = 0;
        for (uint32_t i = 0; i < 64; i++) {
            buf[i] = x;
            x = x * 1103515245u + 12345u;
        }
        for (uint32_t i = 0; i < 64; i++) sum += buf[i] ^ (i * 2654435761u);
        sum += (n * 977u) / 13u + (n * 31u) % 7u;
        printf("SOAK %u %08x\n", (unsigned)n, (unsigned)sum);
    }
}
