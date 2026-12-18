#include <stdint.h>
#include <stdbool.h>
#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "spi_m.h"
#include "irq.h"

// SPI master <-> Pi bit-bang slave at increasing SCK rates (10 MHz / (2*(CLKDIV+1))).
#define SPI_M_PADS_MASK ((1u<<GPIO_PIN_SPI_M_SS)|(1u<<GPIO_PIN_SPI_M_SCK)| \
                         (1u<<GPIO_PIN_SPI_M_MOSI)|(1u<<GPIO_PIN_SPI_M_MISO))
#define TIMEOUT 2000000

static const uint8_t divs[] = { 49, 19, 9, 4, 3, 2, 1 };   // 100k 250k 500k 1M 1.25M 1.67M 2.5M
static const uint16_t khz[] = { 100, 250, 500, 1000, 1250, 1667, 2500 };

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();
    printf("\nSPI sweep (Pi slave)\n");
    gpio_set_ie(1u << GPIO_PIN_SPI_M_MISO);
    gpio_set_altsel(SPI_M_PADS_MASK);

    for (unsigned i = 0; i < sizeof divs; i++) {
        spi_m_init(divs[i], 0);
        uint8_t tx[8], rx[8] = {0}, fr[8] = {0};
        for (int k = 0; k < 8; k++) tx[k] = (uint8_t)(0x30 + i * 16 + k * 3);
        uint32_t a = 0x001000 + i * 0x100;
        bool ok = spi_m_write(APS_OP_WRITE, a, tx, 8, TIMEOUT);
        ok = ok && spi_m_read(APS_OP_READ, a, rx, 8, 0, TIMEOUT);
        ok = ok && spi_m_read(APS_OP_FAST_READ, a, fr, 8, APS_FAST_READ_DUMMY, TIMEOUT);
        int bad = 0;
        for (int k = 0; k < 8; k++) bad += (rx[k] != tx[k]) + (fr[k] != tx[k]);
        printf("%4u kHz: %s (bad bytes %d) rx0=%02x fr0=%02x irq=%x\n",
               khz[i], (ok && !bad) ? "PASS" : "FAIL", bad, rx[0], fr[0],
               (unsigned)spi_m_irq_status());
        spi_m_clear_irq(SPI_M_IRQ_ALL);
    }
    printf("SWEEP DONE\n");
    for (;;) { }
}
