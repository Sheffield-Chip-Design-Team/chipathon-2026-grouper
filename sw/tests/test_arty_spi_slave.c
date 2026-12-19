// Arty A7: the SPI slave with a Raspberry Pi as host (fpga/pi/spi_host.py).
// Runs from the SPI slave interrupt: each word the host writes to INBOX is
// answered with its complement in OUTBOX. A doorbell prints the event counts.
#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "spi_s.h"
#include "irq.h"

#define SPI_S_PADS 0x800Fu   // SS, SCK, MOSI, MISO, ATTN
#define SPI_S_INPUTS 0x0007u

static volatile uint32_t writes, reads, bells, overwritten, refused, last;

void spi_s_irq_handler(void) {
    uint32_t status = spi_s_status() & SPI_S_EVENTS;
    uint32_t word;
    spi_s_clear(status & ~SPI_S_HOST_WROTE);
    if (status & SPI_S_HOST_READ) reads++;
    if (status & SPI_S_OVERWRITTEN) overwritten++;
    if (spi_s_receive(&word)) {
        writes++;
        last = word;
        if (!spi_s_reply(~word)) refused++;
    }
    if (status & SPI_S_DOORBELL) bells++;
}

int main(void) {
    init_uart();
    gpio_set_ie(SPI_S_INPUTS);
    gpio_set_altsel(SPI_S_PADS);
    spi_s_init(SPI_S_EVENTS);
    set_irq_mask(INIT_IRQS_MASK & ~IRQ_SPI_S);
    printf("\nSPI SLAVE READY\n");

    uint32_t seen = 0;
    for (;;) {
        if (bells != seen) {
            seen = bells;
            printf("bell %u: writes=%u reads=%u overwritten=%u refused=%u last=%08x\n",
                   (unsigned)seen, (unsigned)writes, (unsigned)reads,
                   (unsigned)overwritten, (unsigned)refused, (unsigned)last);
        }
    }
}
