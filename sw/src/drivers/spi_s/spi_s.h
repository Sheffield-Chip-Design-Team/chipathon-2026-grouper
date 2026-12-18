#ifndef __SPI_S_H__
#define __SPI_S_H__

#include <stdint.h>
#include <stdbool.h>

#include "config.h"
#include "greg.h"

// SPI slave: four shared bytes each way. RTL: hw/rtl/spi_s/ahb_spi_s_regs.sv,
// host protocol: docs/blocks/spi_s/. The caller sets up the pads (gpio.h):
// ALTSEL on 0-3 and 15, GPIO_IE on 0-2.

#define SPI_S_CTRL_ADDR    (AHB_SPI_S_BASE + 0x00)
#define SPI_S_STATUS_ADDR  (AHB_SPI_S_BASE + 0x04)
#define SPI_S_IRQ_EN_ADDR  (AHB_SPI_S_BASE + 0x08)
#define SPI_S_INBOX_ADDR   (AHB_SPI_S_BASE + 0x0C)
#define SPI_S_OUTBOX_ADDR  (AHB_SPI_S_BASE + 0x10)

// Events: STATUS (write 1 to clear) and IRQ_EN
#define SPI_S_HOST_WROTE   (1u << 0)  // the host has finished writing INBOX
#define SPI_S_HOST_READ    (1u << 1)  // the host has finished reading the reply
#define SPI_S_DOORBELL     (1u << 2)
#define SPI_S_OVERWRITTEN  (1u << 3)  // INBOX written again before it was cleared
#define SPI_S_EVENTS       0xFu
// STATUS only
#define SPI_S_REPLY_READY  (1u << 4)  // a reply is waiting for the host
#define SPI_S_BUSY         (1u << 5)  // a transaction is under way

static inline uint32_t spi_s_status(void)     { return g_rd32(SPI_S_STATUS_ADDR); }
static inline void spi_s_clear(uint32_t mask) { g_wr32(SPI_S_STATUS_ADDR, mask); }

// `events` may interrupt, 0 for polling. The core needs IRQ_SPI_S unmasked as
// well (set_irq_mask()).
static inline void spi_s_init(uint32_t events) {
    g_wr32(SPI_S_CTRL_ADDR, 1);
    spi_s_clear(SPI_S_EVENTS);
    g_wr32(SPI_S_IRQ_EN_ADDR, events);
}

// Take the host's message. False if there is none. Clearing HOST_WROTE is what
// tells the host it may write again, so the word is read first.
// A message is the whole word: INBOX has no reset, so a byte the host did not
// send holds the previous message's value, or anything after power-on.
static inline bool spi_s_receive(uint32_t *word) {
    if ((spi_s_status() & SPI_S_HOST_WROTE) == 0) return false;
    *word = g_rd32(SPI_S_INBOX_ADDR);
    spi_s_clear(SPI_S_HOST_WROTE);
    return true;
}

// Offer a reply and raise ATTN. False if the host has not read the last one.
// Always the whole word: OUTBOX has no reset either (GRPR-SPIS-113).
static inline bool spi_s_reply(uint32_t word) {
    if ((spi_s_status() & SPI_S_REPLY_READY) != 0) return false;
    g_wr32(SPI_S_OUTBOX_ADDR, word);
    return true;
}

#endif // __SPI_S_H__
