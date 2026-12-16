#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "qspi.h"

#include "irq.h"

// The PSRAM through the QSPI memory window (AHB_QSPI_MEM_BASE), from the CPU's
// side: plain loads and stores. PSRAM traffic is QPI only (an SPI-mode read
// cannot meet tCEM; ahb_qspi refuses it), so the test first sends Enter Quad
// Mode 0x35 in single-bit mode, then switches the controller to QPI: window
// reads are Fast Read Quad 0xEB with 6 wait cycles, writes 0x02.
// hw/tb/top/test_soc.py (drive_qspi_mem) hangs hw/tb/models/aps6404l.py on
// the QSPI pads and checks what reached its memory, byte by byte.

#define MEM32 ((volatile uint32_t *)AHB_QSPI_MEM_BASE)
#define MEM16 ((volatile uint16_t *)AHB_QSPI_MEM_BASE)
#define MEM8  ((volatile uint8_t  *)AHB_QSPI_MEM_BASE)

#define QSPI_SIO_PADS ( \
    (1u << GPIO_PIN_QSPI_SIO0) | (1u << GPIO_PIN_QSPI_SIO1) | \
    (1u << GPIO_PIN_QSPI_SIO2) | (1u << GPIO_PIN_QSPI_SIO3) )
#define QSPI_PADS ((1u << GPIO_PIN_QSPI_SCK) | (1u << GPIO_PIN_QSPI_CE_N0) | QSPI_SIO_PADS)

#define TOP_WORD ((AHB_QSPI_MEM_SIZE - 4) / 4)

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();

    g_test_begin("qspi_mem");

    gpio_set_altsel(QSPI_PADS);
    // GPIO_IE gates each pad's input buffer (it resets off): without it every
    // read returns 0s.
    gpio_set_ie(QSPI_SIO_PADS);
    // Bypass the SIO pads' 2-flop input synchronisers. PSRAM traffic runs at
    // CLKDIV 0 (tCEM: a QPI read is 22 SCK = 44 HCLK), where read data through
    // them arrives too late for the controller's sample point and every word
    // comes back shifted. The bypassed path is timed in the SDC.
    g_wr32(GPIO_SYNC_EN_N_ADDR, QSPI_SIO_PADS);

    // Enter Quad Mode: a bare opcode, the one PSRAM command single-bit mode
    // still allows. Then QPI, mode 0, and the 0xEB wait cycles in CMD.DUMMY
    // (TARGET=PSRAM, no START).
    qspi_config(0, false, false);
    G_CHECK(qspi_command(0x35, false, false, 0, false, 0, false, 0, 1000));
    qspi_config(0, true, false);
    // MEMCFG resets to the PSRAM with 6 wait cycles, what 0xEB needs.
    G_CHECK(g_rd32(QSPI_MEMCFG_ADDR) == QSPI_MEMCFG(0, 6));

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
