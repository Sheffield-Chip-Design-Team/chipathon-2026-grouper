#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "qspi.h"

#include "irq.h"

// Running code from the PSRAM through the QSPI memory window.
//
// Hazard3 has one bus port, so instruction fetches reach the window the same
// way loads and stores do. The routine below is copied into the PSRAM and
// called there. It covers:
//   - a backward branch (each loop pass restarts the fetch stream);
//   - stores to RAM from code in the PSRAM (data accesses between fetches);
//   - a call out to RAM and the return into the PSRAM (ra points at the window);
//   - 16 straight-line 32-bit instructions and a run of compressed ones, so the
//     controller can stream sequential fetches and 16-bit instructions straddle
//     word boundaries;
//   - a load from the PSRAM (data at the window) in the middle of the fetches.
// The firmware compares the result with the same computation in C.
// hw/tb/top/test_soc.py (drive_qspi_xip) checks on the PSRAM side that the
// code was fetched from where it was copied, with at least one streamed fetch.
//
// Hazard3 is built without Zifencei and has no instruction cache; its prefetch
// buffer is discarded on the jump, so no fence is needed after the copy.

#define MEM32 ((volatile uint32_t *)AHB_QSPI_MEM_BASE)

#define QSPI_SIO_PADS ( \
    (1u << GPIO_PIN_QSPI_SIO0) | (1u << GPIO_PIN_QSPI_SIO1) | \
    (1u << GPIO_PIN_QSPI_SIO2) | (1u << GPIO_PIN_QSPI_SIO3) )
// CE#1 too: the controller holds it high, so a NOR on the board stays
// deselected rather than floating.
#define QSPI_PADS ((1u << GPIO_PIN_QSPI_SCK) | (1u << GPIO_PIN_QSPI_CE_N0) | \
                   (1u << GPIO_PIN_QSPI_CE_N1) | QSPI_SIO_PADS)

#define XIP_OFFSET  0x1000u           // byte offset of the routine in the PSRAM
#define DATA_OFFSET 0x2000u           // a word the routine loads
#define DATA_VALUE  0x0BADC0DEu
#define LOOPS       8u

// uint32_t xip_routine(uint32_t n, uint32_t *buf, uint32_t (*cb)(uint32_t), const uint32_t *data)
// RV32E: a0-a3 arguments, t0, s0 and ra saved on the stack.
__asm__(
    ".section .rodata.xip,\"a\"\n"
    ".balign 4\n"
    ".global xip_begin\n"
    "xip_begin:\n"
    "    addi  sp, sp, -8\n"
    "    sw    ra, 4(sp)\n"
    "    sw    s0, 0(sp)\n"
    "    li    s0, 0\n"
    "1:  beqz  a0, 2f\n"
    "    slli  t0, a0, 3\n"
    "    xor   t0, t0, a0\n"
    "    add   s0, s0, t0\n"
    "    sw    s0, 0(a1)\n"
    "    addi  a1, a1, 4\n"
    "    addi  a0, a0, -1\n"
    "    j     1b\n"
    "2:  mv    a0, s0\n"
    "    jalr  a2\n"                       // into RAM and back
    "    lw    t0, 0(a3)\n"                // a load from the window
    "    add   a0, a0, t0\n"
    "    .option push\n"
    "    .option norvc\n"
    "    .rept 16\n"
    "    addi  a0, a0, 3\n"
    "    .endr\n"
    "    .option pop\n"
    "    .rept 6\n"
    "    c.addi a0, 1\n"
    "    .endr\n"
    "    lw    s0, 0(sp)\n"
    "    lw    ra, 4(sp)\n"
    "    addi  sp, sp, 8\n"
    "    ret\n"
    ".balign 4\n"
    ".global xip_end\n"
    "xip_end:\n"
    ".text\n");

extern const uint32_t xip_begin[], xip_end[];

typedef uint32_t (*callback_t)(uint32_t);
typedef uint32_t (*xip_fn_t)(uint32_t, uint32_t *, callback_t, const uint32_t *);

static uint32_t callback(uint32_t x) {
    return x * 5u + 7u;
}

static uint32_t expected(uint32_t n, uint32_t *buf) {
    uint32_t acc = 0;
    for (; n; n--) {
        acc += (n << 3) ^ n;
        *buf++ = acc;
    }
    return callback(acc) + DATA_VALUE + 16u * 3u + 6u;
}

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();

    g_test_begin("qspi_xip");

    // Pad set-up and PSRAM bring-up as in test_qspi_mem.c.
    gpio_set_altsel(QSPI_PADS);
    gpio_set_ie(QSPI_SIO_PADS);
    g_wr32(GPIO_SYNC_EN_N_ADDR, QSPI_SIO_PADS);
    // Exit QPI (if a warm reset left the PSRAM there), then Enter Quad Mode.
    G_CHECK(qspi_psram_enter_qpi());

    // Copy the routine and check the copy.
    uint32_t words = (uint32_t)(xip_end - xip_begin);
    for (uint32_t i = 0; i < words; i++)
        MEM32[XIP_OFFSET / 4 + i] = xip_begin[i];
    bool same = true;
    for (uint32_t i = 0; i < words; i++)
        same &= MEM32[XIP_OFFSET / 4 + i] == xip_begin[i];
    G_CHECK(same);
    MEM32[DATA_OFFSET / 4] = DATA_VALUE;

    printf("xip: %u words at %08x\n", (unsigned)words,
           (unsigned)(AHB_QSPI_MEM_BASE + XIP_OFFSET));

    uint32_t buf[LOOPS], want_buf[LOOPS];
    xip_fn_t fn = (xip_fn_t)(AHB_QSPI_MEM_BASE + XIP_OFFSET);
    uint32_t got  = fn(LOOPS, buf, callback, (const uint32_t *)&MEM32[DATA_OFFSET / 4]);
    uint32_t want = expected(LOOPS, want_buf);
    G_CHECK_EQ(got, want);
    bool stores = true;
    for (uint32_t i = 0; i < LOOPS; i++)
        stores &= buf[i] == want_buf[i];
    G_CHECK(stores);

    // A second call: the same code, fetched again.
    G_CHECK_EQ(fn(3, buf, callback, (const uint32_t *)&MEM32[DATA_OFFSET / 4]),
               expected(3, want_buf));

    qspi_status_t s = qspi_status();
    G_CHECK(!s.s.cfg_err && !s.s.addr_err && !s.s.write_blocked);

    puts("QSPI_XIP_DONE");
    return g_test_end();
}
