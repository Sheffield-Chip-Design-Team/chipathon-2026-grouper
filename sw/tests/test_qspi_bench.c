#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "qspi.h"

#include "irq.h"

// Execution speed from the PSRAM against RAM. The same position-independent
// routines are copied to RAM and to the PSRAM (through the QSPI window) and
// timed with mcycle:
//   loop      a 6-instruction loop over 32 words in RAM
//   straight  64 straight-line 32-bit instructions
//   crc       bitwise CRC-32 of 128 bytes, compiled C
// Results are checked against each other; the cycle counts are printed
// ("bench ram: ..." and "bench psram: ...") and logged by hw/tb/top/test_soc.py.
// reports/qspi_review_16_12_2026.md records them, and what three speed-ups
// that were measured and not taken would have changed.

#define MEM32 ((volatile uint32_t *)AHB_QSPI_MEM_BASE)

#define QSPI_SIO_PADS ( \
    (1u << GPIO_PIN_QSPI_SIO0) | (1u << GPIO_PIN_QSPI_SIO1) | \
    (1u << GPIO_PIN_QSPI_SIO2) | (1u << GPIO_PIN_QSPI_SIO3) )
// CE#1 too: the controller holds it high, so a NOR on the board stays
// deselected rather than floating.
#define QSPI_PADS ((1u << GPIO_PIN_QSPI_SCK) | (1u << GPIO_PIN_QSPI_CE_N0) | \
                   (1u << GPIO_PIN_QSPI_CE_N1) | QSPI_SIO_PADS)

// uint32_t loop(const uint32_t *p, uint32_t n): sum of p[i] ^ i
__asm__(
    ".section .rodata.bench,\"a\"\n"
    ".balign 4\n"
    ".option push\n"
    ".option norvc\n"
    ".global b_loop, b_loop_end, b_straight, b_straight_end\n"
    "b_loop:\n"
    "    li    t0, 0\n"
    "    li    t1, 0\n"
    "1:  lw    t2, 0(a0)\n"
    "    xor   t2, t2, t1\n"
    "    add   t0, t0, t2\n"
    "    addi  a0, a0, 4\n"
    "    addi  t1, t1, 1\n"
    "    bne   t1, a1, 1b\n"
    "    mv    a0, t0\n"
    "    ret\n"
    "b_loop_end:\n"
    "b_straight:\n"
    "    .rept 64\n"
    "    addi  a0, a0, 1\n"
    "    .endr\n"
    "    ret\n"
    "b_straight_end:\n"
    ".option pop\n"
    ".text\n");

// A compiled workload: bitwise CRC-32 over a RAM buffer. Call-free and
// position independent, so a copy runs anywhere.
__attribute__((noinline, aligned(4), optimize("O2")))
uint32_t b_crc(const uint8_t *p, uint32_t n) {
    uint32_t crc = 0xffffffffu;
    while (n--) {
        crc ^= *p++;
        for (int k = 0; k < 8; k++)
            crc = (crc >> 1) ^ (0xedb88320u & (0u - (crc & 1u)));
    }
    return ~crc;
}
#define CRC_WORDS 48   // copied from b_crc; longer than the function

extern const uint32_t b_loop[], b_loop_end[], b_straight[], b_straight_end[];

typedef uint32_t (*loop_fn)(const uint32_t *, uint32_t);
typedef uint32_t (*line_fn)(uint32_t);
typedef uint32_t (*crc_fn)(const uint8_t *, uint32_t);

static uint32_t ram_code[88 + CRC_WORDS];
static uint32_t data[32];

static inline uint32_t cycles(void) {
    uint32_t c;
    __asm__ volatile ("csrr %0, mcycle" : "=r"(c));
    return c;
}

static void copy(volatile uint32_t *dst, const uint32_t *src, const uint32_t *end) {
    while (src < end)
        *dst++ = *src++;
}

static void bench(const char *name, loop_fn lp, line_fn ln, crc_fn cr) {
    uint32_t t, a, b, c;
    t = cycles(); (void)lp(data, 32); a = cycles() - t;
    t = cycles(); (void)ln(0);        b = cycles() - t;
    t = cycles(); (void)cr((const uint8_t *)data, 32); c = cycles() - t;
    printf("bench %s: loop %u straight %u crc %u\n", name, (unsigned)a, (unsigned)b, (unsigned)c);
}

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();
    g_test_begin("qspi_bench");

    gpio_set_altsel(QSPI_PADS);
    gpio_set_ie(QSPI_SIO_PADS);
    g_wr32(GPIO_SYNC_EN_N_ADDR, QSPI_SIO_PADS);
    // Exit QPI (if a warm reset left the PSRAM there), then Enter Quad Mode.
    G_CHECK(qspi_psram_enter_qpi());

    for (uint32_t i = 0; i < 32; i++)
        data[i] = i * 0x01010101u;

    const uint32_t *crc_begin = (const uint32_t *)(uintptr_t)&b_crc;
    copy(&MEM32[0x1000 / 4], b_loop, b_loop_end);
    copy(&MEM32[0x1400 / 4], b_straight, b_straight_end);
    copy(&MEM32[0x1800 / 4], crc_begin, crc_begin + CRC_WORDS);
    copy(&ram_code[0], b_loop, b_loop_end);
    copy(&ram_code[16], b_straight, b_straight_end);
    copy(&ram_code[88], crc_begin, crc_begin + CRC_WORDS);

    loop_fn r_lp = (loop_fn)(uintptr_t)&ram_code[0];
    line_fn r_ln = (line_fn)(uintptr_t)&ram_code[16];
    crc_fn  r_cr = (crc_fn)(uintptr_t)&ram_code[88];
    loop_fn p_lp = (loop_fn)(AHB_QSPI_MEM_BASE + 0x1000);
    line_fn p_ln = (line_fn)(AHB_QSPI_MEM_BASE + 0x1400);
    crc_fn  p_cr = (crc_fn)(AHB_QSPI_MEM_BASE + 0x1800);

    G_CHECK_EQ(r_lp(data, 32), p_lp(data, 32));
    G_CHECK_EQ(r_cr((const uint8_t *)data, 32), p_cr((const uint8_t *)data, 32));
    G_CHECK_EQ(p_ln(0), 64u);

    bench("ram", r_lp, r_ln, r_cr);
    bench("psram", p_lp, p_ln, p_cr);

    return g_test_end();
}
