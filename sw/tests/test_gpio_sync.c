// GPIO input synchronisers (V-GPIO-STM-001, V-GPIO-CHK-001, V-CRG-CHK-005).
//
// Pads 0-3 bypass their 2-flop synchroniser (GPIO_SYNC_EN_N), pads 15-18
// keep it. drive_gpio_sync() in hw/tb/top/test_soc.py changes those pads at
// random phases against the clock and times when each change reaches
// GPIO_IN: two clock edges later when synchronised, at once when bypassed.
// Here the firmware sets the pads up, then checks that GPIO_IN reads back
// the final pattern the testbench leaves on them.

#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"

#define BYPASS  0x0000Fu        // pads 0-3
#define SYNCED  0x78000u        // pads 15-18

int main(void) {
  init_uart();
  g_test_begin("gpio_sync");

  g_wr32(GPIO_OE_ADDR, 0);
  g_wr32(GPIO_ALTSEL_ADDR, 0);
  g_wr32(GPIO_SYNC_EN_N_ADDR, BYPASS);
  g_wr32(GPIO_IE_ADDR, BYPASS | SYNCED);
  G_CHECK_EQ(g_rd32(GPIO_SYNC_EN_N_ADDR), BYPASS);

  puts("gpio_sync: ready");
  while (uart_status().s.status_rx_empty) { }   // the testbench is done toggling
  (void) uart_rx();

  // The testbench parks 0b1010 on pads 0-3 and 0b0101 on pads 15-18.
  G_CHECK_EQ(gpio_in() & (BYPASS | SYNCED), 0xAu | (0x5u << 15));
  return g_test_end();
}
