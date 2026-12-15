// ROM reads past the end of the image, and ROM writes (#53, GRPR-SOC-033).
//
// rom_ss holds MEM_WORDS words (the bootloader image, not a power of two), but
// cpu_ss decodes a 1 KiB window (256 words, repeating). Every word past the
// image must read 0, and a store anywhere in the ROM must complete without an
// error and change nothing.
//
// The firmware does not know MEM_WORDS, so it prints a CRC-32 of the whole
// 256-word window after trying to overwrite it, and the testbench
// (drive_rom_oob in hw/tb/top/test_soc.py) compares that with boot.hex padded
// with zeros. Before the fix the words past the image aliased back into it or
// read X, so the CRC differed.

#include <stdint.h>

#include "grouper_std_lib.h"
#include "uart.h"

#define ROM_WORDS (ROM_SIZE / 4)

// After the bank switch this image runs from RAM at 0, and the ROM is in the
// other half of the map.
static volatile uint32_t *rom_base(void) {
  uint32_t bank = *(volatile uint32_t *) BANK_SWITCH_ADDR & 1u;
  return (volatile uint32_t *) (bank ? RAM_BASE : ROM_BASE);
}

static uint32_t crc32_words(volatile uint32_t *p, uint32_t n) {
  uint32_t crc = 0xffffffffu;
  for (uint32_t i = 0; i < n; i++) {
    uint32_t w = p[i];
    for (int b = 0; b < 32; b++) {
      uint32_t bit = (crc ^ (w >> b)) & 1u;
      crc = (crc >> 1) ^ (bit ? 0xedb88320u : 0u);
    }
  }
  return ~crc;
}

int main(void) {
  init_uart();
  g_test_begin("rom_oob");

  volatile uint32_t *rom = rom_base();

  // Writes: word 0 is in the image, word 200 is past it.
  uint32_t w0 = rom[0], w200 = rom[200];
  rom[0]   = ~w0;
  rom[200] = 0xdeadbeefu;
  G_CHECK_EQ(rom[0], w0);
  G_CHECK_EQ(rom[200], w200);
  G_CHECK_EQ(w200, 0);

  // The window repeats every 1 KiB.
  G_CHECK_EQ(rom[ROM_WORDS + 0],   rom[0]);
  G_CHECK_EQ(rom[ROM_WORDS + 255], rom[255]);

  printf("rom_crc: %08x\n", (unsigned) crc32_words(rom, ROM_WORDS));

  return g_test_end();
}
