#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gpio.h"
#include "qspi.h"
#include "irq.h"

// Arty A7 bring-up: read-only probe of the on-board S25FL128S through the
// SoC's QSPI block (CE_N1 = NOR). Only read opcodes are issued, and
// CTRL.FLASH_WRITE_EN is left clear, so the hardware itself refuses any
// transaction with a write data phase to the NOR target.
//
// Total flash traffic is ~15 short transactions, once per boot.

#define QSPI_PADS_MASK ( \
    (1u << GPIO_PIN_QSPI_SCK)   | (1u << GPIO_PIN_QSPI_CE_N0) | \
    (1u << GPIO_PIN_QSPI_CE_N1) | (1u << GPIO_PIN_QSPI_SIO0)  | \
    (1u << GPIO_PIN_QSPI_SIO1)  | (1u << GPIO_PIN_QSPI_SIO2)  | \
    (1u << GPIO_PIN_QSPI_SIO3) )

static bool rd(uint8_t op, bool addr_en, uint32_t addr, uint8_t *v) {
    return qspi_command(op, true, addr_en, addr, true, 0, true, v, 200000);
}

int main(void) {
    set_irq_mask(0xfffffff8);
    init_uart();

    printf("\nGrouperSoC on Arty A7: QSPI flash probe (read-only)\n");

    gpio_set_altsel(QSPI_PADS_MASK);
    qspi_config(4, false, false);   // 10 MHz / (2*5) = 1 MHz SCK, mode 0, 1-bit

    uint8_t v;
    uint8_t mfg = 0, dev = 0, sr1 = 0, jedec = 0;

    // 0x90 (REMS): addr 0 returns manufacturer first, addr 1 returns device
    // first. The first transaction after the pads switch to QSPI is a dummy.
    bool ok = rd(0x90, true, 0x000000, &mfg);
    ok = ok && rd(0x90, true, 0x000000, &mfg);
    ok = ok && rd(0x90, true, 0x000001, &dev);
    printf("REMS(0x90): mfg=0x%02x dev=0x%02x  (S25FL128S: 0x01 / 0x17)\n", mfg, dev);

    ok = ok && rd(0x9F, false, 0, &jedec);           // JEDEC ID, first byte only
    printf("JEDEC(0x9F) byte0=0x%02x\n", jedec);

    ok = ok && rd(0x05, false, 0, &sr1);             // Read Status Register 1
    printf("SR1(0x05)=0x%02x  WIP=%d WEL=%d\n", sr1, sr1 & 1, (sr1 >> 1) & 1);

    printf("READ(0x03) @0x000000:");
    for (uint32_t i = 0; i < 32; i++) {
        ok = ok && rd(0x03, true, i, &v);
        printf(" %02x", v);
        if ((i & 15) == 15) printf("\n%24s", "");
    }
    printf("\n");

    qspi_status_t st = qspi_status();
    printf("QSPI status=0x%x ok=%d\n", (unsigned)st.raw, ok);
    printf("%s\n", (ok && mfg == 0x01) ? "FLASH PROBE PASS" : "FLASH PROBE FAIL");

    for (;;) { }
}
