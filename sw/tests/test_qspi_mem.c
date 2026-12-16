#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "qspi.h"

#include "irq.h"

// The PSRAM through the QSPI memory window (AHB_QSPI_MEM_BASE), from the CPU's
// side: plain loads and stores, no command registers. Single-bit SPI mode, so
// the controller uses Read 0x03 / Write 0x02, which hw/tb/models/aps6404l.py
// models. hw/tb/top/test_soc.py (drive_qspi_mem) hangs that model on the QSPI
// pads and checks what reached its memory, byte by byte.

#define MEM32 ((volatile uint32_t *)AHB_QSPI_MEM_BASE)
#define MEM16 ((volatile uint16_t *)AHB_QSPI_MEM_BASE)
#define MEM8  ((volatile uint8_t  *)AHB_QSPI_MEM_BASE)

// SCK, CE#0, SIO0 (out) and SIO1 (in): all single-bit mode needs.
#define QSPI_SPI_PADS ( \
    (1u << GPIO_PIN_QSPI_SCK)   | \
    (1u << GPIO_PIN_QSPI_CE_N0) | \
    (1u << GPIO_PIN_QSPI_SIO0)  | \
    (1u << GPIO_PIN_QSPI_SIO1) )

#define TOP_WORD ((AHB_QSPI_MEM_SIZE - 4) / 4)

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();

    g_test_begin("qspi_mem");

    gpio_set_altsel(QSPI_SPI_PADS);
    // io_ss routes SIO1 through, but GPIO_IE still gates the pad's input
    // buffer (it resets off). Without it every read returns 0s.
    gpio_set_ie(1u << GPIO_PIN_QSPI_SIO1);
    // Bypass SIO1's 2-flop input synchroniser. Through it, read data arrives
    // too late for the controller's sample point at CLKDIV 1 and every word
    // comes back shifted one bit (0xA5000000 -> 0x52000000). CLKDIV 4 with
    // the synchroniser also works.
    g_wr32(GPIO_SYNC_EN_N_ADDR, 1u << GPIO_PIN_QSPI_SIO1);
    qspi_config(1, false, false);   // CLKDIV 1, single-bit, mode 0
    g_wr32(QSPI_CMD_ADDR, 0);       // TARGET=PSRAM, no dummy; no START

    // Four sequential words: the controller may stream them in one CE# window.
    for (uint32_t i = 0; i < 4; i++)
        MEM32[0x40 + i] = 0xA5000000u | (i * 0x00010203u);
    bool words = true;
    for (uint32_t i = 0; i < 4; i++)
        words &= MEM32[0x40 + i] == (0xA5000000u | (i * 0x00010203u));
    G_CHECK(words);

    // Byte and halfword stores, read back at other widths.
    MEM8[0x200] = 0x11; MEM8[0x201] = 0x22; MEM8[0x202] = 0x33; MEM8[0x203] = 0x44;
    MEM16[0x102] = 0xBEEF; MEM16[0x103] = 0xCAFE;
    G_CHECK(MEM32[0x80] == 0x44332211u);
    G_CHECK(MEM32[0x81] == 0xCAFEBEEFu);
    G_CHECK(MEM8[0x205] == 0xBE);
    G_CHECK(MEM16[0x101] == 0x4433);

    // The last word of the 8 MiB window.
    MEM32[TOP_WORD] = 0x5A5A1234u;
    G_CHECK(MEM32[TOP_WORD] == 0x5A5A1234u);

    qspi_status_t s = qspi_status();
    G_CHECK(!s.s.cfg_err && !s.s.addr_err && !s.s.write_blocked);

    puts("QSPI_MEM_DONE");
    return g_test_end();
}
