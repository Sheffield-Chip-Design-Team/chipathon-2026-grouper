#include <stdint.h>
#include <stdbool.h>

#include "config.h"
#include "drivers/gpio/gpio.h"
#include "drivers/qspi/qspi.h"
#include "drivers/uart/uart.h"
#include "irq/irq.h"
#include "lib/grouper_std_lib.h"
#include "lib/gtest.h"

// The Tiny Tapeout QSPI PMOD: its W25Q128 flash and its first PSRAM on one bus,
// wired as fixture D of docs/guide/bring-up-plan.md. ERASES the flash's 4 KiB
// sector at 0x3FF000, the last one the memory window reaches.
// The flash is used in single-bit mode, the PSRAM in QPI.

#define MEM32 ((volatile uint32_t *)AHB_QSPI_MEM_BASE)

#define SIO_PADS ((1u << GPIO_PIN_QSPI_SIO0) | (1u << GPIO_PIN_QSPI_SIO1) | \
                  (1u << GPIO_PIN_QSPI_SIO2) | (1u << GPIO_PIN_QSPI_SIO3))
#define PADS     ((1u << GPIO_PIN_QSPI_SCK) | (1u << GPIO_PIN_QSPI_CE_N0) | \
                  (1u << GPIO_PIN_QSPI_CE_N1) | SIO_PADS)

#define SECTOR   0x3FF000u
#define FLASH_WE (1u << 3)                      // CTRL.FLASH_WRITE_EN
#define T        100000u                        // cycles, for one command
#define ERASE_T  (SYS_CLK_HZ)                   // 1 s; the part's limit is 0.4 s

static bool flash(uint8_t op, bool addr_en, uint32_t addr, uint32_t *tx) {
    return qspi_command(op, false, addr_en, addr, tx != 0, 0, true, tx, T);
}

static bool flash_read(uint8_t op, bool addr_en, uint32_t addr, uint32_t *rx) {
    return qspi_command(op, true, addr_en, addr, true, 0, true, rx, T);
}

static bool flash_ready(void) {
    uint32_t start = g_cycles(), st;
    do {
        if (!flash_read(0x05, false, 0, &st)) return false;
    } while ((st & 1u) && (g_cycles() - start) < ERASE_T);
    return !(st & 1u);
}

static bool program(uint32_t word, uint32_t value) {
    return flash(0x06, false, 0, 0) && flash(0x02, true, SECTOR + 4 * word, &value) && flash_ready();
}

static void use_flash(uint32_t ctrl) {
    qspi_config(0, false, false);
    if (ctrl) g_wr32(QSPI_CTRL_ADDR, ctrl);
    g_wr32(QSPI_MEMCFG_ADDR, QSPI_MEMCFG(1, 0));    // window: 0x03 to the flash
}

static void use_psram(void) {
    qspi_config(0, true, false);
    g_wr32(QSPI_MEMCFG_ADDR, QSPI_MEMCFG(0, 6));
}

int main(void) {
    uint32_t id = 0, w;
    bool ok;

    set_irq_mask(0xfffffff8);
    init_uart();
    g_test_begin("qspi_pmod");

    gpio_set_altsel(PADS);
    gpio_set_ie(SIO_PADS);
    g_wr32(GPIO_SYNC_EN_N_ADDR, SIO_PADS);      // see test_qspi_mem.c

    // Reset the flash, then read the ID twice: on an FPGA board the first
    // transaction after the pads were switched over returned wrong data.
    use_flash(0);
    flash(0x66, false, 0, 0);
    flash(0x99, false, 0, 0);
    g_delay_us(50);
    flash_read(0x9F, false, 0, &id);
    G_CHECK(flash_read(0x9F, false, 0, &id));
    id &= 0xFFFFFF;
    printf("flash id %x\n", id);
    ok = id == 0x1840EF || id == 0x1870EF;      // W25Q128JV -IQ, -IM
    G_CHECK(ok);
    if (!ok) return g_test_end();               // not the part: do not erase it

    // Write enable is refused until CTRL.FLASH_WRITE_EN is set.
    qspi_command(0x06, false, false, 0, false, 0, true, 0, 1000);
    G_CHECK(qspi_status().s.write_blocked);

    // Zero the first, a middle and the last word, so that an erase the flash
    // ignored cannot look like success on a sector that was already blank.
    use_flash(FLASH_WE);
    ok = program(0, 0) && program(511, 0) && program(1023, 0);
    G_CHECK(ok && (MEM32[SECTOR / 4] | MEM32[SECTOR / 4 + 511] | MEM32[SECTOR / 4 + 1023]) == 0);
    ok = flash(0x06, false, 0, 0) && flash(0x20, true, SECTOR, 0) && flash_ready();
    w = 0xFFFFFFFFu;
    for (uint32_t i = 0; i < 1024; i++) w &= MEM32[SECTOR / 4 + i];
    G_CHECK(ok && w == 0xFFFFFFFFu);

    for (uint32_t i = 0; ok && i < 4; i++) {
        ok = program(i, 0xC0DE1200u + i * 0x01010101u);
    }
    G_CHECK(ok);
    use_flash(0);                               // write protection back on
    G_CHECK(flash_read(0x03, true, SECTOR + 4, &w) && w == 0xC1DF1301u);

    // The PSRAM shares SCK and SD0-3. Copy the flash words into it.
    G_CHECK(qspi_psram_enter_qpi());
    for (uint32_t i = 0; i < 4; i++) {
        use_flash(0);
        w = MEM32[SECTOR / 4 + i];
        use_psram();
        MEM32[0x40 + i] = w;
    }
    ok = true;
    for (uint32_t i = 0; i < 4; i++) ok &= MEM32[0x40 + i] == 0xC0DE1200u + i * 0x01010101u;
    G_CHECK(ok);

    // And the PSRAM's traffic did not disturb the flash.
    use_flash(0);
    G_CHECK(MEM32[SECTOR / 4 + 3] == 0xC3E11503u && MEM32[SECTOR / 4 + 4] == 0xFFFFFFFFu);

    qspi_status_t s = qspi_status();
    G_CHECK(!s.s.cfg_err && !s.s.addr_err && !s.s.write_blocked);
    return g_test_end();
}
