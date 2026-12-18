// The chip's SPI master talking to its own SPI slave, with the slave side run
// from interrupts and ATTN (pad 15) wired to an interrupt pad (16).
#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "irq.h"
#include "spi_s_host.h"

#define PAD16 (1u << 16)

static volatile uint32_t events, attn, message;

void spi_s_irq_handler(void) {
  uint32_t word, status = spi_s_status() & SPI_S_EVENTS;
  events |= status;
  spi_s_clear(status & ~SPI_S_HOST_WROTE);
  if (spi_s_receive(&word)) message = word;
}

void gpio_irq_handler(void) { gpio_irq_clear(PAD16); attn++; }

// Run one transaction and return the events it caused
static uint32_t host(uint8_t command, uint32_t data, uint32_t n) {
  events = 0;
  host_start(command, data, n);
  if (!host_wait()) return 0xBADu;
  for (volatile uint32_t wait = 0; wait < 20; wait++) {}
  return events;
}

static uint32_t host_data(uint32_t n) {
  uint32_t word = 0;
  for (uint32_t i = 0; i < n; i++) word |= (g_rd32(SPI_M_DATA_ADDR) & 0xFF) << (8 * i);
  return word;
}

int main(void) {
  init_uart();
  g_test_begin("spi_s_loop");
  host_init();
  spi_s_init(SPI_S_EVENTS);
  gpio_irq_enable(PAD16, 0);
  set_irq_mask(INIT_IRQS_MASK & ~(IRQ_SPI_S | IRQ_GPIO));

  G_CHECK_EQ_T(host(HOST_WRITE | 0x4, 0x44332211u, 4), SPI_S_HOST_WROTE, "wrote");
  G_CHECK_EQ_T(message, 0x44332211u, "inbox");
  G_CHECK_EQ_T(host(HOST_WRITE | 0x1, 1, 1), SPI_S_DOORBELL, "doorbell");

  G_CHECK_EQ_T(attn, 0, "attn low");
  G_CHECK_T(spi_s_reply(0xCAFEF00Du), "reply");
  G_CHECK_T(!spi_s_reply(0), "reply pending");
  G_CHECK_EQ_T(host(0x0, 0, 1), 0, "status read");
  G_CHECK_EQ_T(host_data(1), 0xA1, "host status");
  G_CHECK_EQ_T(attn, 1, "attn");
  G_CHECK_EQ_T(host(0x8, 0, 4), SPI_S_HOST_READ, "read");
  G_CHECK_EQ_T(host_data(4), 0xCAFEF00Du, "outbox");
  G_CHECK_EQ_T(spi_s_status(), 0, "idle");

  // Two messages with the CPU not looking: the second is flagged and lands
  set_irq_mask(INIT_IRQS_MASK);
  host(HOST_WRITE | 0x4, 0x11111111u, 4);
  host(HOST_WRITE | 0x4, 0x22222222u, 4);
  G_CHECK_EQ_T(spi_s_status(), SPI_S_HOST_WROTE | SPI_S_OVERWRITTEN, "overwritten");
  G_CHECK_EQ_T(g_rd32(SPI_S_INBOX_ADDR), 0x22222222u, "second");

  return g_test_end();
}
