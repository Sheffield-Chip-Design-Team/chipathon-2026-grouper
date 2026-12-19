// Every interrupt source, and both of its enables. All seven events are raised
// first, then: nothing may interrupt with everything off, with only the core's
// enables on, or with only the peripherals' enables on; with both on, each
// source must reach its own handler, once, and no other.
#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "irq.h"
#include "qspi.h"
#include "spi_s_host.h"

#define PAD17 (1u << 17)

static volatile uint32_t count[IRQ_NUM];

static void fired(uint32_t n) { count[n]++; }

void uart_rx_handler(uint8_t c)       { (void) c; fired(0); }
void uart_error_handler(uint32_t s)   { (void) s; fired(1); }
void spi_s_irq_handler(void)          { spi_s_clear(SPI_S_EVENTS); fired(2); }
void spi_m_irq_handler(void)          { spi_m_clear_irq(SPI_M_IRQ_ALL); fired(3); }
// 4, QSPI, keeps the default handler, which must mask that source and no other
void gpio_irq_handler(void)           { gpio_irq_clear(PAD17); fired(5); }
void uart_tx_irq_handler(void)        { set_irq_mask(INIT_IRQS_MASK); fired(6); }

static uint32_t total(void) {
  uint32_t sum = 0;
  for (volatile uint32_t wait = 0; wait < 20; wait++) {}
  for (uint32_t n = 0; n < IRQ_NUM; n++) sum += count[n];
  return sum;
}

int main(void) {
  uint32_t off, core_only, periph_only, wrong = 0;

  init_uart();
  g_test_begin("irq_sources");
  host_init();

  // Raise everything. Nothing has been enabled since reset.
  spi_s_init(0);
  host_start(HOST_WRITE | 0x1, 1, 1);   // SPI slave: doorbell; SPI master: done
  bool sent = host_wait();
  qspi_config(0, false, false);         // the PSRAM only takes commands at CLKDIV 0
  bool qspi = qspi_command(0x66, false, false, 0, false, 0, false, 0, 20000);
  gpio_irq_clear(GPIO_IRQ_PADS);
  puts("irq_sources: send");
  // From here to the last check: no printing, no UART STATUS reads. They would
  // clear the UART error.
  // No timeout: on the bench a person sends the bytes and raises the pad. In
  // simulation the testbench does it, and the sim timeout catches a hang.
  bool pad = g_poll(GPIO_IN_ADDR, PAD17, PAD17, 0);

  off = total();

  set_irq_mask(INIT_IRQS_MASK & ~(IRQ_SPI_S | IRQ_SPI_M | IRQ_QSPI | IRQ_GPIO));
  core_only = total();
  uint32_t mask_after = set_irq_mask(INIT_IRQS_MASK);   // a default handler would show here

  g_wr32(SPI_S_IRQ_EN_ADDR, SPI_S_EVENTS);
  g_wr32(SPI_M_IRQ_EN_ADDR, SPI_M_IRQ_TXN_COMPLETE);
  g_set_bits(SPI_M_CTRL_ADDR, 1u << 16);
  g_set_bits(QSPI_CTRL_ADDR, 1u << 4);
  g_wr32(GPIO_IRQ_EN_ADDR, PAD17);
  periph_only = total();

  // One at a time. UART error (1) first: serving UART RX also reports it.
  static const uint8_t order[IRQ_NUM] = { 1, 0, 2, 3, 4, 5, 6 };
  uint32_t served = 0;
  for (uint32_t i = 0; i < IRQ_NUM; i++) {
    uint32_t n = order[i];
    uint32_t before = total();
    set_irq_mask(INIT_IRQS_MASK & ~(IRQ_UART_RX << n));
    uint32_t after = total();
    uint32_t mask = set_irq_mask(INIT_IRQS_MASK);
    if (n == 4) {
      if (mask != INIT_IRQS_MASK || after != before) wrong |= 1u << n;
    } else if (count[n] == 0 || after - before != count[n]) {
      wrong |= 1u << n;
    }
    served += after - before;
  }

  G_CHECK_T(sent && qspi && pad, "events raised");
  G_CHECK_EQ_T(off, 0, "all off");
  G_CHECK_EQ_T(core_only, 0, "core only");
  G_CHECK_EQ_T(mask_after, INIT_IRQS_MASK & ~(IRQ_SPI_S | IRQ_SPI_M | IRQ_QSPI | IRQ_GPIO), "core only, qspi");
  G_CHECK_EQ_T(periph_only, 0, "periph only");
  G_CHECK_EQ_T(wrong, 0, "wrong handler");
  // One each; the badly framed byte may or may not reach the RX FIFO as well
  G_CHECK_EQ_T(served - count[0], 5, "once each");

  return g_test_end();
}
