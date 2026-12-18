// GrouperSoC FPGA demo (Nexys 4 DDR). A RAM image: load it with
// sw/scripts/load_fw.py, or preload it into the bitstream (fpga/sw/preload.py).
// Built by fpga/sw/build_fpga_sw.sh for 40 MHz / 115200 baud.
//
// Everything here goes through the SoC's own peripherals, as on silicon:
//   UART      menu, with the RX interrupt delivering every key
//   GPIO      switches, buttons, RGB LEDs (software PWM), chip selects
//   SPI       one bus: ADXL362 accelerometer (hardware SS on pad 4),
//             7-segment display (CS# on pad 8), PDM microphone (select, pad 15)
//   counters  mcycle / minstret for timing and CPI
//
// Needs SW13 up: the pads above are the QSPI Pmod's otherwise.
// Pad map and board wiring: fpga/rtl/grouper_nexys4ddr_top.sv.

#include <stdint.h>
#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "gtime.h"
#include "irq.h"
#include "gpio.h"
#include "spi_m.h"

// ---------------------------------------------------------------- pads
#define PAD_SW0      0          // SW0-3 on pads 0-3
#define PAD_DISP_CS  8          // display CS#, active low
#define PAD_RGB0     9          // LED16 R,G,B = 9,10,11; LED17 R,G,B = 12,13,14
#define PAD_MIC_SEL  15
#define PAD_BTN0     16         // BTNU, BTNL, BTNR, BTND = 16..19

#define SPI_PADS     (0xFu << GPIO_PIN_SPI_M_SS)               // 4-7
#define RGB_PADS     (0x3Fu << PAD_RGB0)
#define OUT_PADS     ((1u << PAD_DISP_CS) | RGB_PADS | (1u << PAD_MIC_SEL))
#define IN_PADS      (0xFu | (1u << GPIO_PIN_SPI_M_MISO) | (0xFu << PAD_BTN0))

#define SPI_CLKDIV   9          // 40 MHz / (2 * 10) = 2 MHz
#define SPI_TIMEOUT  200000u

// ---------------------------------------------------------------- UART keys
// Every received byte arrives through the trap handler (irq.c calls this).
static volatile uint8_t  rx_buf[16];
static volatile uint32_t rx_head, rx_tail, irq_bytes;

void uart_rx_handler(uint8_t c) {
    uint32_t next = (rx_head + 1) & 15u;
    if (next != rx_tail) { rx_buf[rx_head] = c; rx_head = next; }
    irq_bytes++;
}

static bool key_ready(void) { return rx_head != rx_tail; }

static int key_get(void) {
    if (!key_ready()) return -1;
    int c = rx_buf[rx_tail];
    rx_tail = (rx_tail + 1) & 15u;
    return c;
}

static int key_wait(void) { int c; while ((c = key_get()) < 0) {} return c; }

// ---------------------------------------------------------------- CSRs
#define CSR_READ(name) ({ uint32_t v_; __asm__ volatile ("csrr %0, " #name : "=r"(v_)); v_; })

// ---------------------------------------------------------------- SPI bus
static void spi_xfer_cfg(spi_m_cmd_t cmd) {
    spi_m_clear_irq(SPI_M_IRQ_ALL);
    cmd.s.start = 1;
    g_wr32(SPI_M_CMD_ADDR, cmd.raw);
}

static bool spi_done(void) {
    return g_poll(SPI_M_IRQ_STATUS_ADDR, SPI_M_IRQ_TXN_COMPLETE, SPI_M_IRQ_TXN_COMPLETE, SPI_TIMEOUT);
}

// Data-only write (no command or address phase), feeding the 4-deep TX FIFO.
static bool spi_write_raw(const uint8_t *d, uint32_t len) {
    uint32_t pushed = 0;
    while (pushed < len && !spi_m_status().s.tx_full) g_wr8(SPI_M_DATA_ADDR, d[pushed++]);
    spi_m_cmd_t cmd = {0};
    cmd.s.data_en = 1;
    cmd.s.data_len = (len - 1) & 0xFF;
    spi_xfer_cfg(cmd);
    while (pushed < len) {
        if (!g_poll(SPI_M_STATUS_ADDR, 1u << 2, 0, SPI_TIMEOUT)) return false;
        g_wr8(SPI_M_DATA_ADDR, d[pushed++]);
    }
    return spi_done();
}

// Optional one-byte command and one-byte address, then `len` bytes read.
static bool spi_read(int op, int addr, uint8_t *d, uint32_t len) {
    spi_m_cmd_t flush = {0};
    flush.s.rx_flush = 1;
    g_wr32(SPI_M_CMD_ADDR, flush.raw);
    spi_m_cmd_t cmd = {0};
    if (op >= 0)   { cmd.s.cmd_en = 1; cmd.s.opcode = (uint8_t) op; }
    if (addr >= 0) { g_wr32(SPI_M_ADDR_ADDR, (uint32_t) addr); cmd.s.addr_en = 1; cmd.s.addr_bytes = SPI_M_ADDR_1B; }
    cmd.s.data_en = 1;
    cmd.s.dir = 1;
    cmd.s.data_len = (len - 1) & 0xFF;
    spi_xfer_cfg(cmd);
    for (uint32_t i = 0; i < len; i++) {
        if (!g_poll(SPI_M_STATUS_ADDR, 1u << 3, 0, SPI_TIMEOUT)) return false;
        d[i] = (uint8_t) g_rd32(SPI_M_DATA_ADDR);
    }
    return spi_done();
}

// ---------------------------------------------------------------- display
static void disp_frame(const uint8_t *d, uint32_t len) {
    gpio_clr_pins(1u << PAD_DISP_CS);
    spi_write_raw(d, len);
    gpio_set_pins(1u << PAD_DISP_CS);
}

static void disp_hex(uint32_t v) {
    uint8_t b[4] = { v >> 24, v >> 16, v >> 8, v };
    disp_frame(b, 4);
}

// Segment patterns {dp,g,f,e,d,c,b,a} for the characters the demo prints.
static uint8_t seg_of(char c) {
    static const char     ch[]  = "0123456789AbCdEFGHIJLnoPrStUuy-_ ";
    static const uint8_t  seg[] = {0x3f,0x06,0x5b,0x4f,0x66,0x6d,0x7d,0x07,0x7f,0x6f,
                                   0x77,0x7c,0x39,0x5e,0x79,0x71,0x3d,0x76,0x06,0x1e,
                                   0x38,0x54,0x5c,0x73,0x50,0x6d,0x78,0x3e,0x1c,0x6e,0x40,0x08,0x00};
    for (int pass = 0; pass < 2; pass++) {               // exact case, then the other
        for (int i = 0; ch[i]; i++) if (ch[i] == c) return seg[i];
        c = (c >= 'a' && c <= 'z') ? c - 32 : (c >= 'A' && c <= 'Z') ? c + 32 : c;
    }
    return 0x00;
}

static void disp_text(const char *s) {          // first 8 characters
    uint8_t b[8];
    for (int i = 0; i < 8; i++) b[i] = *s ? seg_of(*s++) : 0;
    disp_frame(b, 8);
}

// A bar graph: `n` of 16 half-digit segments lit from the left.
static void disp_bar(uint32_t n) {
    uint8_t b[8];
    for (int i = 0; i < 8; i++) {
        uint32_t lit = (n > 2u * i) ? n - 2u * i : 0;
        b[i] = lit >= 2 ? 0x36 : (lit == 1 ? 0x30 : 0x00);   // both / left verticals
    }
    disp_frame(b, 8);
}

// ---------------------------------------------------------------- RGB LEDs
// Software PWM for one frame of `us` microseconds. Duty values 0-63; the
// LEDs are very bright, so callers keep them low.
static void rgb_frame(const uint8_t duty[6], uint32_t us) {
    uint32_t t0 = g_cycles(), span = us * (SYS_CLK_HZ / 1000000u);
    uint32_t base = gpio_out() & ~RGB_PADS;
    while (g_cycles() - t0 < span) {
        for (uint32_t step = 0; step < 64; step++) {
            uint32_t v = base;
            for (int i = 0; i < 6; i++) if (duty[i] > step) v |= 1u << (PAD_RGB0 + i);
            gpio_write(v);
        }
    }
    gpio_write(base);
}

static void hue(uint32_t h, uint8_t level, uint8_t *rgb) {   // h 0-191
    uint32_t seg = h / 64, f = h % 64;
    uint8_t up = (uint8_t)(f * level / 64), down = (uint8_t)(level - up);
    rgb[0] = seg == 0 ? down : seg == 2 ? up : 0;
    rgb[1] = seg == 0 ? up   : seg == 1 ? down : 0;
    rgb[2] = seg == 1 ? up   : seg == 2 ? down : 0;
}

// 64 / 32 division without libgcc's __udivdi3 (only 32-bit operations).
static uint32_t div64_32(uint64_t n, uint32_t d) {
    uint32_t hi = (uint32_t)(n >> 32), lo = (uint32_t) n, r = 0, q = 0;
    for (int i = 63; i >= 0; i--) {
        uint32_t top = r >> 31;
        r = (r << 1) | ((i >= 32 ? hi >> (i - 32) : lo >> i) & 1u);
        if (top || r >= d) { r -= d; if (i < 32) q |= 1u << i; }
    }
    return q;                                  // low 32 bits of the quotient
}

// ---------------------------------------------------------------- demos
static void demo_info(void) {
    uint32_t misa = CSR_READ(misa);
    printf("\nGrouperSoC on Nexys 4 DDR (FPGA build of the taped-out RTL)\n  ISA      RV%u",
           (misa >> 30) == 1 ? 32u : 64u);
    for (int i = 0; i < 26; i++) if (misa & (1u << i)) putchar('A' + i);
    printf("  (misa 0x%08x)\n", (unsigned) misa);
    printf("  mvendorid 0x%08x  marchid 0x%08x  mimpid 0x%08x\n",
           (unsigned) CSR_READ(mvendorid), (unsigned) CSR_READ(marchid), (unsigned) CSR_READ(mimpid));
    printf("  clock    %u MHz   RAM %u KiB   ROM: silicon bootloader rebuilt for 40 MHz\n",
           (unsigned)(SYS_CLK_HZ / 1000000u), (unsigned)(RAM_SIZE / 1024u));
    printf("  uptime   %u ms\n", (unsigned) div64_32(g_cycles64(), SYS_CLK_HZ / 1000u));
    disp_text("GrOUPEr");
}

static uint32_t crc32(const uint8_t *p, uint32_t n) {
    uint32_t c = 0xFFFFFFFFu;
    while (n--) { c ^= *p++; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & -(c & 1u)); }
    return ~c;
}

static void bench(const char *name, uint32_t c0, uint32_t i0, uint32_t result) {
    uint32_t dc = g_cycles() - c0, di = g_instret() - i0;
    printf("  %-14s %8u cycles %8u instr  CPI %u.%02u  -> %u\n", name, (unsigned) dc, (unsigned) di,
           (unsigned)(dc / di), (unsigned)((dc % di) * 100u / di), (unsigned) result);
}

static void demo_bench(void) {
    static uint8_t sieve[256];          // odd numbers below 4096
    uint32_t c0, i0, r;
    puts("\nBenchmarks (mcycle / minstret)");

    c0 = g_cycles(); i0 = g_instret();
    r = crc32((const uint8_t *) 0, 4096);                     // this image, from RAM
    bench("crc32 4 KiB", c0, i0, r);

    c0 = g_cycles(); i0 = g_instret();
    memset(sieve, 0, sizeof sieve); r = 1;                    // count 2
    for (uint32_t n = 3; n < 4096; n += 2) {
        if (sieve[n >> 4] & (1u << ((n >> 1) & 7))) continue;
        r++;
        for (uint32_t m = n * n; m < 4096; m += 2 * n) sieve[m >> 4] |= 1u << ((m >> 1) & 7);
    }
    bench("primes < 4096", c0, i0, r);

    volatile uint32_t a = 123457, b = 1009, acc = 0;
    c0 = g_cycles(); i0 = g_instret();
    for (int k = 0; k < 256; k++) acc += a * b;
    bench("256 x mul", c0, i0, acc);
    c0 = g_cycles(); i0 = g_instret();
    for (int k = 0; k < 256; k++) acc += a / b;
    bench("256 x div", c0, i0, acc);
    disp_hex(r);
}

static void demo_lights(void) {
    static const char msg[] = "        HELLO - GrOUPEr SoC - rISC-U        ";
    puts("\nLight show - any key to stop");
    uint8_t duty[6];
    uint32_t h = 0, pos = 0, tick = 0;
    while (!key_ready()) {
        hue(h, 12, duty); hue((h + 96) % 192, 12, duty + 3);
        rgb_frame(duty, 20000);
        h = (h + 2) % 192;
        if (++tick % 12 == 0) {
            disp_text(msg + pos);
            if (msg[++pos + 7] == 0) pos = 0;
        }
    }
}

static void demo_inputs(void) {
    puts("\nInputs - press buttons, flip SW0-3 (any key to stop)");
    static const char *const btn[] = { "up", "left", "right", "down" };
    uint32_t last = gpio_in();
    while (!key_ready()) {
        uint32_t now = gpio_in(), diff = now ^ last;
        for (int i = 0; i < 4; i++) {
            if (diff & (1u << (PAD_BTN0 + i)))
                printf("  button %-5s %s\n", btn[i], (now >> (PAD_BTN0 + i)) & 1 ? "pressed" : "released");
            if (diff & (1u << (PAD_SW0 + i)))
                printf("  SW%d %s\n", i, (now >> (PAD_SW0 + i)) & 1 ? "up" : "down");
        }
        if (diff) disp_hex(((now >> PAD_BTN0) & 0xF) << 4 | (now & 0xF));
        last = now;
        g_delay_ms(5);
    }
}

#define ACL_WRITE 0x0A
#define ACL_READ  0x0B

static void demo_accel(void) {
    uint8_t id[3], xyz[6], cmd[3];
    puts("\nAccelerometer (ADXL362 on the SPI master) - any key to stop");
    if (!spi_read(ACL_READ, 0x00, id, 3)) { puts("  SPI timeout"); return; }
    printf("  ID %02x %02x %02x %s\n", id[0], id[1], id[2],
           (id[0] == 0xAD && id[1] == 0x1D && id[2] == 0xF2) ? "(ADXL362)" : "(unexpected)");
    cmd[0] = ACL_WRITE; cmd[1] = 0x2D; cmd[2] = 0x02;         // POWER_CTL: measure
    spi_write_raw(cmd, 3);
    g_delay_ms(50);
    uint32_t t = 0;
    while (!key_ready()) {
        if (!spi_read(ACL_READ, 0x0E, xyz, 6)) { puts("  SPI timeout"); return; }
        int16_t v[3];
        // 12-bit two's complement, 1 mg/LSB at +-2 g; the high byte is already sign-extended.
        for (int i = 0; i < 3; i++) v[i] = (int16_t)(xyz[2 * i] | (xyz[2 * i + 1] << 8));
        if (t++ % 8 == 0) printf("  x %5d  y %5d  z %5d mg\n", v[0], v[1], v[2]);
        uint8_t duty[6];
        for (int i = 0; i < 3; i++) {
            int a = v[i] < 0 ? -v[i] : v[i];
            duty[i] = duty[i + 3] = (uint8_t)(a > 1000 ? 16 : a * 16 / 1000);
        }
        disp_hex(((uint32_t)(uint16_t) v[0] << 16) | (uint16_t) v[1]);
        rgb_frame(duty, 40000);
    }
    cmd[2] = 0x00;                                            // standby
    spi_write_raw(cmd, 3);
}

static uint32_t ones8(uint8_t b) {
    static const uint8_t nib[16] = {0,1,1,2,1,2,2,3,1,2,2,3,2,3,3,4};
    return nib[b & 15] + nib[b >> 4];
}

static void demo_mic(void) {
    static uint8_t pdm[128];
    puts("\nMicrophone level (PDM sampled by the SPI master) - talk or clap, any key to stop");
    gpio_set_pins(1u << PAD_MIC_SEL);
    g_delay_ms(20);                                           // mic wake-up
    uint32_t avg = 0, t = 0;
    while (!key_ready()) {
        if (!spi_read(-1, -1, pdm, sizeof pdm)) { puts("  SPI timeout"); break; }
        // Ones per 16-byte (128-sample) chunk tracks the audio waveform;
        // its spread across chunks is the loudness.
        uint32_t cnt[8], mean = 0, dev = 0;
        for (int c = 0; c < 8; c++) {
            uint32_t n = 0;
            for (int i = 0; i < 16; i++) n += ones8(pdm[c * 16 + i]);
            cnt[c] = n; mean += n;
        }
        mean /= 8;
        for (int c = 0; c < 8; c++) dev += cnt[c] > mean ? cnt[c] - mean : mean - cnt[c];
        avg = (avg * 7 + dev * 2) / 8;
        uint32_t lvl = avg > 64 ? 16 : avg / 4;
        disp_bar(lvl);
        uint8_t duty[6] = { (uint8_t) lvl, (uint8_t)(16 - lvl), 0, (uint8_t) lvl, (uint8_t)(16 - lvl), 0 };
        rgb_frame(duty, 5000);
        if (t++ % 64 == 0) printf("  level %2u/16 (ones %u/128)\n", (unsigned) lvl, (unsigned) mean);
    }
    gpio_clr_pins(1u << PAD_MIC_SEL);
}

static void demo_echo(void) {
    puts("\nInterrupt echo - type; every byte arrives through the UART RX interrupt. ESC to stop");
    uint32_t start = irq_bytes;
    for (;;) {
        int c = key_wait();
        if (c == 27) break;
        printf("  '%c' 0x%02x  (interrupt byte #%u)\n", c >= 32 && c < 127 ? c : '.', c,
               (unsigned)(irq_bytes - start));
        disp_hex(irq_bytes - start);
    }
}

// ---------------------------------------------------------------- main
int main(void) {
    init_uart();
    gpio_write(1u << PAD_DISP_CS);                            // CS# high before it is driven
    gpio_set_oe(OUT_PADS);
    gpio_set_altsel(SPI_PADS);
    gpio_set_ie(IN_PADS);
    spi_m_init(SPI_CLKDIV, 0);
    set_irq_mask(INIT_IRQS_MASK & ~IRQ_UART_RX);

    demo_info();
    for (;;) {
        puts("\n[i]nfo [b]ench [l]ights [s]witches [a]ccel [m]ic [u]art-irq");
        int c = key_wait();
        while (key_get() >= 0) {}                             // drop CR/LF
        switch (c) {
            case 'i': demo_info();   break;
            case 'b': demo_bench();  break;
            case 'l': demo_lights(); break;
            case 's': demo_inputs(); break;
            case 'a': demo_accel();  break;
            case 'm': demo_mic();    break;
            case 'u': demo_echo();   break;
            default: break;
        }
        while (key_get() >= 0) {}
    }
}
