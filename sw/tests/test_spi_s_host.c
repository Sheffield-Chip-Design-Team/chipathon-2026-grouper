#include <stdint.h>

#include "config.h"
#include "drivers/gpio/gpio.h"
#include "drivers/spi_s/spi_s.h"
#include "drivers/uart/uart.h"
#include "irq/irq.h"
#include "lib/grouper_std_lib.h"

// The SPI slave against an external host, sw/bringup/spi_host.py on a Raspberry
// Pi (BU-837). Runs from the slave's interrupt and never ends: each word the
// host writes is answered with its complement, and a doorbell prints the counts.
// From Timothy Newman's Arty test (branch timn/arty-fpga-emulation).

#define SPI_S_PADS   0x800Fu   // SS, SCK, MOSI, MISO, ATTN
#define SPI_S_INPUTS 0x0007u

static volatile uint32_t writes, reads, bells, overwritten, refused;

void spi_s_irq_handler(void) {
    uint32_t status = spi_s_status() & SPI_S_EVENTS, word;
    spi_s_clear(status & ~SPI_S_HOST_WROTE);
    if (status & SPI_S_HOST_READ) reads++;
    if (status & SPI_S_OVERWRITTEN) overwritten++;
    if (spi_s_receive(&word)) {
        writes++;
        if (!spi_s_reply(~word)) refused++;
    }
    if (status & SPI_S_DOORBELL) bells++;
}

int main(void) {
    uint32_t seen = 0;
    init_uart();
    gpio_set_ie(SPI_S_INPUTS);
    gpio_set_altsel(SPI_S_PADS);
    spi_s_init(SPI_S_EVENTS);
    set_irq_mask(INIT_IRQS_MASK & ~IRQ_SPI_S);
    puts("SPI SLAVE READY");
    for (;;) {
        if (bells == seen) continue;
        seen = bells;
        printf("bell %u: writes=%u reads=%u overwritten=%u refused=%u\n", (unsigned)seen,
               (unsigned)writes, (unsigned)reads, (unsigned)overwritten, (unsigned)refused);
    }
}
