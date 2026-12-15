// UART RX interrupt: the testbench sends four bytes once asked, and they must
// arrive through the trap handler, not by polling.
#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gtime.h"
#include "irq.h"

#define EXPECTED 4

static volatile char got[EXPECTED + 1];
static volatile uint32_t count;

void uart_rx_handler(uint8_t c) {
  if (count < EXPECTED) got[count] = (char) c;
  count++;
}

int main(void) {
  init_uart();
  g_test_begin("uart_irq");

  G_CHECK_EQ(set_irq_mask(0xfffffff8 & ~IRQ_UART_RX), 0xfffffff8);
  puts("irq: send");

  uint32_t start = g_cycles();
  while (count < EXPECTED && (g_cycles() - start) < 200000u) {}

  set_irq_mask(0xfffffff8);
  G_CHECK_EQ(count, EXPECTED);
  G_CHECK_STR((const char *) got, "IRQ!");

  return g_test_end();
}
