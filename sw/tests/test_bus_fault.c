// Bus faults from the fabric's default slave (V-IC-CHK-006, GRPR-IC-004/005).
//
// 0x8000_7000 was the SPI slave's window; on the Hazard3 SoC nothing decodes
// it, nor 0x8000_8000 past the last peripheral. A load or store there must
// get the two-cycle ERROR, which Hazard3 takes as a load (mcause 5) or store
// (mcause 7) access fault, and a faulting load must leave its destination
// register alone. The fabric drives HRDATA = 0xBAADBEEF in that response;
// the CPU discards it, so drive_bus_fault() in hw/tb/top/test_soc.py checks
// it on the bus.

#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "irq.h"

#define HOLE_SPI_S 0x80007000u
#define HOLE_PAST  0x80008000u

static volatile uint32_t faults, last_cause;

// Count the fault and skip the instruction (2 or 4 bytes).
uint32_t trap_exception(uint32_t mcause, uint32_t mepc) {
  faults++;
  last_cause = mcause;
  uint16_t insn = *(volatile uint16_t *) mepc;
  return mepc + (((insn & 3u) == 3u) ? 4u : 2u);
}

static uint32_t load(uint32_t addr) {
  uint32_t v;
  __asm__ volatile ("li %0, 0x5a5a5a5a\n\tlw %0, 0(%1)" : "=&r" (v) : "r" (addr) : "memory");
  return v;
}

int main(void) {
  init_uart();
  g_test_begin("bus_fault");

  G_CHECK_EQ(load(HOLE_SPI_S), 0x5a5a5a5au);
  G_CHECK_EQ(faults, 1);
  G_CHECK_EQ(last_cause, 5);

  *(volatile uint32_t *) HOLE_PAST = 1;
  G_CHECK_EQ(faults, 2);
  G_CHECK_EQ(last_cause, 7);

  // A decoded peripheral still answers normally afterwards.
  G_CHECK_EQ(load(AHB_GPIO_BASE) == 0x5a5a5a5au, 0);
  G_CHECK_EQ(faults, 2);

  return g_test_end();
}
