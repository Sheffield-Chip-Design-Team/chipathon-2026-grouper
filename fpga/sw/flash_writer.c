// Runs before the raycaster: writes its texture pack to the QSPI Pmod's flash
// if needed, and makes the shaded copies in PSRAM. Separate from raycaster.c
// because the two do not fit in 8 KiB together. The PSRAM keeps its contents
// from one image to the next: going back to the ROM resets only the CPU.
// Driven by fpga.py raycast, at 115200 baud:
//
//   -> "FW1 id=<jedec> pack=<0|1> crc=<crc in the header>\n"
//   <- 'E' <blocks>            erase that many 64 KiB blocks     -> '.' each, then 'K' or '!'
//   <- 'P' <page:2, msb first> <256 bytes> <xor>                 -> 'K', '?' (bad xor: resend) or '!'
//   <- 'V'                     check the pack's CRC              -> 'K' or '!'
//   <- 'X'                     test the PSRAM, fill it           -> 'K', or '!' if it does not work
//   <- 'Z'                     back to the boot ROM
#include "rc_board.h"

#define FLASH_WRITE_EN (1u << 3)
#define PACK_CMAPS     0x0400u        // in the body: see make_assets.py
#define PACK_TEX       0x1000u

static uint8_t page[256] __attribute__((aligned(4)));

static bool flash_cmd(uint8_t op) { return qspi_command(op, false, false, 0, false, 0, true, 0, 10000); }

// Software reset, then the JEDEC ID: 0x001840ef for a W25Q128
static uint32_t flash_init(void) {
    uint32_t id = 0;
    qspi_config(0, false, false);
    flash_cmd(0x66);
    flash_cmd(0x99);
    g_delay_us(50);                                  // tRST 30 us
    qspi_command(0x9F, true, false, 0, true, 0, true, &id, 10000);
    return id & 0xFFFFFF;
}

static uint32_t crc32_word(uint32_t crc, uint32_t w) {
    static const uint32_t t[16] = {
        0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac, 0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
        0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c, 0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c };
    crc ^= w;
    for (int i = 0; i < 8; i++) crc = (crc >> 4) ^ t[crc & 15];
    return crc;
}

// CRC-32 (zlib's) of the pack body in flash, if a plausible pack is there. The
// window must be on the flash. Returns whether it matches the header.
static bool pack_check(uint32_t *crc_out) {
    uint32_t len = MEM32[2], crc = 0xffffffffu;
    *crc_out = MEM32[3];
    if (MEM32[0] != PACK_MAGIC || MEM32[1] != 1 || len > PACK_MAX || (len & 3)) return false;
    const volatile uint32_t *p = &MEM32[PACK_BODY / 4];
    for (len >>= 2; len; len--) crc = crc32_word(crc, *p++);
    return ~crc == *crc_out;
}

static bool flash_wait(uint32_t ms) {
    uint32_t t = g_cycles(), st;
    do {
        st = 0xff;
        if (!qspi_command(0x05, true, false, 0, true, 0, true, &st, 10000)) return false;
        if (!(st & 1)) return true;
    } while (g_cycles() - t < ms * (SYS_CLK_HZ / 1000));
    return false;
}

static bool flash_erase(uint32_t addr) {
    return flash_cmd(0x06) && qspi_command(0xD8, false, true, addr, false, 0, true, 0, 10000) && flash_wait(2500);
}

// The controller sends four data bytes per command, so a page is 64 programs
static bool flash_page(uint32_t addr) {
    for (int i = 0; i < 64; i++) {
        uint32_t w = ((uint32_t *)page)[i];
        if (w == 0xffffffffu) continue;
        if (!flash_cmd(0x06) || !qspi_command(0x02, false, true, addr + 4 * i, true, 0, true, &w, 10000) || !flash_wait(5))
            return false;
    }
    return true;
}

static void write_mode(void) {
    qspi_config(0, false, false);
    g_wr32(QSPI_CTRL_ADDR, FLASH_WRITE_EN);
}

static bool verify_page(uint32_t addr) {
    bool ok = true;
    window_flash();
    for (int i = 0; i < 64; i++) ok &= MEM32[addr / 4 + i] == ((uint32_t *)page)[i];
    return ok;
}

static bool psram_test(void) {
    if (!qspi_psram_enter_qpi()) return false;
    window_psram();
    bool ok = true;
    for (int pass = 0; pass < 2; pass++)
        for (uint32_t i = 0; i < 64; i++) {
            uint32_t a = (i * 0x1F35B) & 0x1FFFFF, v = (a * 0x9E3779B1u) ^ 0x5AA5C33Cu;
            if (pass) ok &= MEM32[a] == v; else MEM32[a] = v;
        }
    MEM8[5] = 0x3C;
    return ok && MEM8[5] == 0x3C;
}

// Copy the textures from flash to PSRAM once per shade, through the colour map.
static void expand(void) {
    window_flash();
    static uint32_t map32[64];
    uint32_t *buf = (uint32_t *)page, body_len = MEM32[2], levels = MEM32[4];
    uint8_t *map = (uint8_t *)map32;
    for (uint32_t l = 0; l < levels; l++) {
        window_flash();
        for (int i = 0; i < 64; i++) map32[i] = MEM32[(PACK_BODY + PACK_CMAPS) / 4 + l * 64 + i];
        for (uint32_t a = PACK_TEX; a < body_len; a += 128) {
            window_flash();
            for (int i = 0; i < 32; i++) buf[i] = MEM32[(PACK_BODY + a) / 4 + i];
            for (int i = 0; i < 128; i++) page[i] = map[page[i]];
            window_psram();
            for (int i = 0; i < 32; i++) MEM32[(l * LEVEL_STRIDE + a) / 4 + i] = buf[i];
        }
    }
}

int main(void) {
    init_uart();
    pads_init();
    uint32_t id = flash_init(), crc;
    window_flash();
    bool pack = pack_check(&crc);
    put_str("FW1 id=");
    put_hex(id, 6);
    put_str(" pack=");
    put_hex(pack, 1);
    put_str(" crc=");
    put_hex(crc, 8);
    put_str("\n");

    for (;;) {
        bool ok = true;
        switch (uart_blocking_rx()) {
        case 'E':
            write_mode();
            for (uint32_t i = 0, n = uart_blocking_rx(); ok && i < n; i++) {
                ok = flash_erase(i << 16);
                uart_tx('.');
            }
            break;
        case 'P': {
            uint32_t addr = uart_blocking_rx() << 8;
            uint8_t x = 0;
            addr = (addr | uart_blocking_rx()) << 8;
            for (int i = 0; i < 256; i++) x ^= page[i] = uart_blocking_rx();
            if (x != uart_blocking_rx()) { uart_tx('?'); continue; }
            write_mode();
            ok = flash_page(addr) && verify_page(addr);
            break;
        }
        case 'V':
            window_flash();
            ok = pack_check(&crc);
            break;
        case 'X':
            window_flash();
            ok = pack_check(&crc) && psram_test();
            if (ok) {
                expand();
                MEM32[0] = PACK_READY ^ crc;
            }
            break;
        case 'Z':
            reboot_to_rom();
            break;
        default:
            continue;
        }
        uart_tx(ok ? 'K' : '!');
    }
}
