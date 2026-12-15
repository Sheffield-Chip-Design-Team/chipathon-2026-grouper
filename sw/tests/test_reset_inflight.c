#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "debug.h"
#include "gpio.h"
#include "spi_m.h"

#include "irq.h"

// A CPU-only reset must not orphan a peripheral transfer in flight (#44).
//
// Round 1 writes the bank switch register and, in the very next instruction,
// a 32-bit store to the SPI master's DATA register. Hazard3 issues that
// store's address phase during the bank switch store's data phase, so it is
// in its data phase, three wait states long, when the bank switch asks for the
// CPU reset. cpu_ss must let it finish with the CPU's write data before it
// resets the CPU.
//
// The CPU reset does not touch the peripherals, so the SPI master keeps what
// the store pushed. Round 2, after the reset, sends those four bytes to the
// APS6404L model and reads them back. Before the fix the reset landed mid-
// store: HWDATA collapsed to the CPU's reset value and the FIFO took that.
//
// Writing 1 to the bank switch register while already in bank 1 changes no
// mapping; it only resets the CPU, which restarts this image from 0. The SPI
// master's ADDR register carries the round across the reset: its top byte is
// never sent (3-byte addresses), so it doubles as the marker.

#define SPI_M_PADS_MASK ( \
    (1u << GPIO_PIN_SPI_M_SS)   | \
    (1u << GPIO_PIN_SPI_M_SCK)  | \
    (1u << GPIO_PIN_SPI_M_MOSI) | \
    (1u << GPIO_PIN_SPI_M_MISO) )

#define TIMEOUT     20000
#define PSRAM_ADDR  0x012345u
#define ROUND1_MARK (0xA5000000u | PSRAM_ADDR)
#define WORD        0xDDCCBBAAu   // sent AA, BB, CC, DD

#define ST_BUSY     (1u << 0)
#define ST_TX_EMPTY (1u << 1)
#define ST_TX_FULL  (1u << 2)

static void uart_drain(void) {
  // Let round 1's output finish before the reset; the UART runs on, but the
  // restarted image re-initialises it.
  uart_status_t st;
  do {
    st = uart_status();
  } while (!st.s.status_tx_empty || st.s.status_tx_active);
}

__attribute__((noreturn, noinline))
static void bank_switch_then_store(void) {
  register uint32_t one   asm("t0") = 1;
  register uint32_t bs    asm("t1") = BANK_SWITCH_ADDR;
  register uint32_t data  asm("t2") = SPI_M_DATA_ADDR;
  register uint32_t word  asm("a5") = WORD;
  __asm__ volatile (
    ".balign 4\n"
    "sw %[one], 0(%[bs])\n"
    "sw %[word], 0(%[data])\n"
    "1: j 1b\n"
    :
    : [one] "r"(one), [bs] "r"(bs), [data] "r"(data), [word] "r"(word)
    : "memory");
  __builtin_unreachable();
}

static void round1(void) {
  puts("reset_inflight: round 1");

  gpio_set_ie(1u << GPIO_PIN_SPI_M_MISO);
  gpio_set_altsel(SPI_M_PADS_MASK);
  spi_m_init(1, 0);

  spi_m_cmd_t flush = {0};
  flush.s.tx_flush = 1;
  flush.s.rx_flush = 1;
  g_wr32(SPI_M_CMD_ADDR, flush.raw);
  spi_m_clear_irq(SPI_M_IRQ_ALL);

  g_wr32(SPI_M_ADDR_ADDR, ROUND1_MARK);
  uart_drain();
  bank_switch_then_store();
}

int main(void) {
  set_irq_mask(0xfffffff8);
  init_uart();

  if (g_rd32(SPI_M_ADDR_ADDR) != ROUND1_MARK)
    round1();   // does not return

  g_test_begin("reset_inflight");

  // All four lanes of the in-flight store reached the FIFO, and none was
  // dropped.
  G_CHECK_EQ_T(g_rd32(SPI_M_STATUS_ADDR) & (ST_TX_FULL | ST_BUSY), ST_TX_FULL,
               "fifo");
  G_CHECK_EQ_T(spi_m_irq_status() & SPI_M_IRQ_OVERFLOW, 0, "overflow");

  // Send them as they are: the data phase drains the FIFO round 1 filled.
  g_wr32(SPI_M_ADDR_ADDR, PSRAM_ADDR);
  spi_m_cmd_t cmd = {0};
  cmd.s.start      = 1;
  cmd.s.opcode     = APS_OP_WRITE;
  cmd.s.cmd_en     = 1;
  cmd.s.addr_en    = 1;
  cmd.s.addr_bytes = SPI_M_ADDR_3B;
  cmd.s.data_en    = 1;
  cmd.s.dir        = 0;
  cmd.s.data_len   = 4 - 1;
  g_wr32(SPI_M_CMD_ADDR, cmd.raw);
  G_CHECK_T(g_poll(SPI_M_STATUS_ADDR, ST_BUSY | ST_TX_EMPTY, ST_TX_EMPTY, TIMEOUT),
            "write");

  uint8_t rx[4] = { 0 };
  G_CHECK_T(spi_m_read(APS_OP_READ, PSRAM_ADDR, rx, 4, 0, TIMEOUT), "read");
  uint32_t got = rx[0] | (rx[1] << 8) | ((uint32_t)rx[2] << 16) | ((uint32_t)rx[3] << 24);
  G_CHECK_EQ(got, WORD);

  return g_test_end();
}
