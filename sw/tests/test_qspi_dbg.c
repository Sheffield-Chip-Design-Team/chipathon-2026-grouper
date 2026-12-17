#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "qspi.h"

#include "irq.h"

// The debugger's view of the QSPI memory window. hw/tb/top/test_soc.py
// (drive_qspi_dbg) drives Hazard3's debug module over JTAG and uses System Bus
// Access (SBA) on the window, which shares cpu_ss's one bus port with the CPU:
//
//   phase 1  the CPU spins reading a flag word in the PSRAM while the debugger
//            reads the pattern below and writes a word and the flag: SBA and
//            CPU window accesses interleave on the bus;
//   phase 2  the debugger halts the CPU, reads and writes the window, makes the
//            window refuse an access (CLKDIV 1, see GRPR-QSPI-029) to check the
//            AHB ERROR comes back as sberror, restores CTRL, and resumes.
//
// After each phase the firmware checks what the debugger wrote.

#define MEM32 ((volatile uint32_t *)AHB_QSPI_MEM_BASE)

#define QSPI_SIO_PADS ( \
    (1u << GPIO_PIN_QSPI_SIO0) | (1u << GPIO_PIN_QSPI_SIO1) | \
    (1u << GPIO_PIN_QSPI_SIO2) | (1u << GPIO_PIN_QSPI_SIO3) )
// CE#1 too: the controller holds it high, so a NOR on the board stays
// deselected rather than floating.
#define QSPI_PADS ((1u << GPIO_PIN_QSPI_SCK) | (1u << GPIO_PIN_QSPI_CE_N0) | \
                   (1u << GPIO_PIN_QSPI_CE_N1) | QSPI_SIO_PADS)

// Word indices in the window; the testbench uses the same offsets.
#define PATTERN   0x100u              // 4 words the debugger reads
#define FLAG      0x180u              // the debugger writes FLAG1 then FLAG2
#define DBG_WORD1 0x181u
#define DBG_WORD2 0x182u
#define FLAG1     0xD0D0F1A9u
#define FLAG2     0xD0D0F1AAu
#define POLLS     40000u              // ~50 cycles each: 200 ms at 10 MHz

static bool wait_flag(uint32_t value) {
    for (uint32_t i = 0; i < POLLS; i++)
        if (MEM32[FLAG] == value)
            return true;
    return false;
}

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();

    g_test_begin("qspi_dbg");

    gpio_set_altsel(QSPI_PADS);
    gpio_set_ie(QSPI_SIO_PADS);
    g_wr32(GPIO_SYNC_EN_N_ADDR, QSPI_SIO_PADS);
    // Exit QPI (if a warm reset left the PSRAM there), then Enter Quad Mode.
    G_CHECK(qspi_psram_enter_qpi());

    for (uint32_t i = 0; i < 4; i++)
        MEM32[PATTERN + i] = 0x600DF00Du + i * 0x01010101u;
    MEM32[FLAG] = 0;

    puts("QSPI_DBG_PHASE1");
    G_CHECK(wait_flag(FLAG1));
    G_CHECK_EQ(MEM32[DBG_WORD1], 0x5EED0001u);

    puts("QSPI_DBG_PHASE2");
    G_CHECK(wait_flag(FLAG2));
    G_CHECK_EQ(MEM32[DBG_WORD2], 0x5EED0002u);

    // The debugger left CTRL as it found it and cleared the CFG_ERR it caused.
    qspi_status_t s = qspi_status();
    G_CHECK(!s.s.cfg_err && !s.s.addr_err && !s.s.write_blocked);
    G_CHECK_EQ(MEM32[PATTERN + 3], 0x600DF00Du + 3u * 0x01010101u);

    puts("QSPI_DBG_DONE");
    return g_test_end();
}
