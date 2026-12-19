#include <stdint.h>
#include <stdbool.h>
#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "spi_m.h"
#include "irq.h"

// Arty A7 bring-up: SPI master (pads 4-7 -> ChipKit SPI header) against the
// Raspberry Pi bit-bang slave (fpga/pi/spi_slave_psram.c).
#define SPI_M_PADS_MASK ((1u<<GPIO_PIN_SPI_M_SS)|(1u<<GPIO_PIN_SPI_M_SCK)| \
                         (1u<<GPIO_PIN_SPI_M_MOSI)|(1u<<GPIO_PIN_SPI_M_MISO))
#define TIMEOUT 2000000

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();
    printf("\nGrouperSoC on Arty A7: SPI master <-> Raspberry Pi\n");

    gpio_set_ie(1u << GPIO_PIN_SPI_M_MISO);
    gpio_set_altsel(SPI_M_PADS_MASK);
    spi_m_init(SYS_CLK_HZ / 200000 - 1, 0);   // 100 kHz, what the Pi slave keeps up with

    static const uint8_t tx[4] = { 0xDE, 0xAD, 0xBE, 0xEF };
    uint8_t rx[4] = {0}, fr[4] = {0};
    bool ok = spi_m_cmd_only(APS_OP_RESET_EN, TIMEOUT);
    ok = ok && spi_m_cmd_only(APS_OP_RESET, TIMEOUT);
    ok = ok && spi_m_write(APS_OP_WRITE, 0x012345, tx, 4, TIMEOUT);
    ok = ok && spi_m_read(APS_OP_READ, 0x012345, rx, 4, 0, TIMEOUT);
    ok = ok && spi_m_read(APS_OP_FAST_READ, 0x012345, fr, 4, APS_FAST_READ_DUMMY, TIMEOUT);
    printf("wrote  de ad be ef\n");
    printf("read   %02x %02x %02x %02x\n", rx[0], rx[1], rx[2], rx[3]);
    printf("fast   %02x %02x %02x %02x\n", fr[0], fr[1], fr[2], fr[3]);
    bool match = true;
    for (int i = 0; i < 4; i++) match = match && rx[i] == tx[i] && fr[i] == tx[i];
    printf("irq=0x%x ok=%d\n", (unsigned)spi_m_irq_status(), ok);
    printf("%s\n", (ok && match) ? "SPI PI PASS" : "SPI PI FAIL");
    for (;;) { }
}
