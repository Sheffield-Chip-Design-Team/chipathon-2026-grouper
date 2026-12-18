// The SPI master as a host for the chip's own SPI slave. hw/tb/top/test_soc.py
// (loop_spi) joins the pads. The round trip through both sets of synchronisers
// needs a slower SCK than an outside host does: HCLK/32.
#ifndef __SPI_S_HOST_H__
#define __SPI_S_HOST_H__

#include "gpio.h"
#include "spi_m.h"
#include "spi_s.h"

#define HOST_WRITE 0x80u

static void host_init(void) {
  gpio_set_ie(0x87u | GPIO_IRQ_PADS);   // slave SS/SCK/MOSI, master MISO, interrupt pads
  gpio_set_altsel(0x80FFu);
  spi_m_init(15, 0);
}

// One transaction: command byte, then n (1-4) data bytes
static void host_start(uint8_t command, uint32_t data, uint32_t n) {
  bool read = (command & HOST_WRITE) == 0;
  spi_m_clear_irq(SPI_M_IRQ_ALL);
  if (!read)
    for (uint32_t i = 0; i < n; i++) g_wr8(SPI_M_DATA_ADDR, (uint8_t) (data >> (8 * i)));
  spi_m_cmd_t cmd = {0};
  cmd.s.start = 1;
  cmd.s.opcode = command;
  cmd.s.cmd_en = 1;
  cmd.s.data_en = 1;
  cmd.s.dir = read;
  cmd.s.data_len = (n - 1) & 0xFF;
  g_wr32(SPI_M_CMD_ADDR, cmd.raw);
}

static bool host_wait(void) {
  return g_poll(SPI_M_IRQ_STATUS_ADDR, SPI_M_IRQ_TXN_COMPLETE, SPI_M_IRQ_TXN_COMPLETE, 20000);
}

#endif
