// Board support shared by raycaster.c and flash_writer.c: the Tiny Tapeout QSPI
// Pmod (W25Q128 flash on CE1, APS6404L PSRAM on CE0) and small UART helpers.
// No printf: the raycaster has to fit in 8 KiB.

#ifndef RC_BOARD_H
#define RC_BOARD_H

#include <stdint.h>
#include <stdbool.h>

#include "config.h"
#include "greg.h"
#include "gtime.h"
#include "gpio.h"
#include "qspi.h"
#include "uart.h"

#define MEM8   ((volatile uint8_t *)AHB_QSPI_MEM_BASE)
#define MEM32  ((volatile uint32_t *)AHB_QSPI_MEM_BASE)

#define QSPI_SIO_PADS  (0xFu << GPIO_PIN_QSPI_SIO0)
#define QSPI_ALL_PADS  (QSPI_SIO_PADS | (1u << GPIO_PIN_QSPI_SCK) | (1u << GPIO_PIN_QSPI_CE_N0) | (1u << GPIO_PIN_QSPI_CE_N1))
#define BTN_PADS       (0xFu << 16)

#define PACK_MAGIC    0x43524853u     // "SHRC"
#define PACK_BODY     0x100u
#define PACK_MAX      0x100000u

// In PSRAM: the pack body once per shade, LEVEL_STRIDE apart, from address 0.
// The body's first 4 KiB are not copied; word 0 there is PACK_READY ^ the pack's
// CRC once the copies are complete.
#define LEVEL_STRIDE  0x40000u
#define PACK_READY    0x52454459u

static __attribute__((unused)) void put_str(const char *s) { while (*s) uart_tx(*s++); }
static __attribute__((unused)) void put_hex(uint32_t v, int digits) {
    while (digits--) uart_tx("0123456789abcdef"[(v >> (4 * digits)) & 15]);
}

static bool uart_has_rx(void) { return !uart_status().s.status_rx_empty; }

// One received byte, or -1 after `cycles`
static __attribute__((unused)) int uart_rx_timeout(uint32_t cycles) {
    uint32_t t = g_cycles();
    while (!uart_has_rx()) if (g_cycles() - t > cycles) return -1;
    return uart_rx();
}

// Back to the boot ROM, as after CPU_RESET
static void reboot_to_rom(void) {
    while (!uart_status().s.status_tx_empty || uart_status().s.status_tx_active) {}
    g_wr32(BANK_SWITCH_ADDR, 0);
    for (;;) {}
}

static void pads_init(void) {
    gpio_set_altsel(QSPI_ALL_PADS);
    gpio_set_ie(QSPI_SIO_PADS | BTN_PADS);
    g_wr32(GPIO_SYNC_EN_N_ADDR, QSPI_SIO_PADS);      // SIO is sampled against SCK: no synchroniser
}

// The memory window on the flash (single-bit 0x03 reads) or the PSRAM (QPI
// 0xEB reads, 6 wait cycles)
// The flash runs at CLKDIV 1: half rate, twice the time for its data to return.
static void window_flash(void) { qspi_config(1, false, false); g_wr32(QSPI_MEMCFG_ADDR, QSPI_MEMCFG(1, 0)); }
static void window_psram(void) { qspi_config(0, true, false);  g_wr32(QSPI_MEMCFG_ADDR, QSPI_MEMCFG(0, 6)); }

#endif
