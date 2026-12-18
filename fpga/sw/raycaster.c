// A textured SHaRC cube spinning in a raycast room, on GrouperSoC.
//
// Textures live in the QSPI Pmod's flash. flash_writer.c, which runs first,
// copies them to the PSRAM in eight shades, and they are drawn from there;
// without a working PSRAM they are drawn straight from flash at full brightness. The picture goes out of the UART to
// fpga/sw/rc_view.py. The drawing itself is rc_core.h.
//
// At 115200 baud:
//   -> "RC1 clk=<hex Hz> psram=<0|1> crc=<crc>\n"
//   <- 'G' <div>      switch the UART to clk / (8 * (div + 1)), send LINK_TEST
//                     bytes 0,1,2...; a 'K' at the new rate starts the demo,
//                     silence for 0.5 s goes back to 115200
//   <- 'Z'            back to the boot ROM (also while running)
// then packets: a5 <row> <len> <payload> <s1> <s2>, s1/s2 being the running sum
// of row, len and payload, and the sum of those sums.
//   row 0-119: pixels, tokens 00-7f n+1 literals, 80-bf n+1 unchanged since the
//              last frame, c0-ff n+1 of the next byte
//   row 240:   end of frame: number (2), cycles for the frame (4), flags (1)
// Keys: + - spin, [ ] zoom, a axis, c camera, p pause, f textures from flash.
// Buttons: BTNL/BTNR spin, BTNU/BTND zoom.
#include "rc_board.h"

static const uint8_t *tx_p, *tx_end;

// Top up the UART's 4-byte FIFO from the packet being sent
static inline __attribute__((always_inline)) void tx_pump(void) {
    while (tx_p != tx_end && !(g_rd32(AHB_UART_BASE + 4 * UART_STATUS_ADDR) & 2))
        g_wr8(AHB_UART_BASE + 4 * UART_TXDATA_ADDR, *tx_p++);
}
#define PUMP() tx_pump()
#include "rc_core.h"

#define PREV_FRAME   0x400000u            // last frame sent, in PSRAM
#define LINK_TEST    64

static uint8_t  line[RC_W] __attribute__((aligned(4)));
static uint8_t  pkt[2][RC_W + 12];        // one being sent, one being built
static uint8_t  cur;
static bool     psram_ok, use_psram;

static void pkt_send(uint8_t row, uint32_t len) {     // payload is at pkt[cur] + 3
    uint8_t *p = pkt[cur], s1 = 0, s2 = 0;
    p[0] = 0xA5; p[1] = row; p[2] = len;
    for (uint32_t i = 1; i < len + 3; i++) {
        s1 += p[i]; s2 += s1;
        if ((i & 15) == 0) PUMP();
    }
    p[len + 3] = s1; p[len + 4] = s2;
    while (tx_p != tx_end) PUMP();
    tx_p = p; tx_end = p + len + 5;
    cur ^= 1;
    PUMP();
}

// line[] as tokens. `old` is the same row of the last frame, or 0 to send all.
RC_HOT static uint32_t encode(uint8_t *out, const uint8_t *old) {
    uint8_t *o = out, *lit = 0;
    int x = 0;
    while (x < RC_W) {
        int n = 0, r = 1;
        if (old) while (x + n < RC_W && n < 64 && line[x + n] == old[x + n]) n++;
        if (n >= 2) { *o++ = 0x80 | (n - 1); x += n; lit = 0; continue; }
        while (x + r < RC_W && r < 64 && line[x + r] == line[x]) r++;
        if (r >= 3) { *o++ = 0xC0 | (r - 1); *o++ = line[x]; x += r; lit = 0; continue; }
        if (!lit || *lit == 0x7f) { lit = o++; *lit = 0xff; }
        (*lit)++;
        *o++ = line[x++];
        if ((x & 7) == 0) PUMP();
    }
    return o - out;
}

static void use_textures(bool psram) {
    use_psram = psram;
    if (psram) {
        window_psram();
        tex_base = (const uint8_t *)AHB_QSPI_MEM_BASE;
        tex_stride = LEVEL_STRIDE;
    } else {
        window_flash();
        tex_base = (const uint8_t *)AHB_QSPI_MEM_BASE + PACK_BODY;
        tex_stride = 0;
    }
}

static void set_baud_div(uint32_t div) {
    uart_status_t s;
    do s = uart_status(); while (!s.s.status_tx_empty || s.s.status_tx_active);
    g_delay_us(100);
    g_wr32(AHB_UART_BASE, (div << 16) | 0x6F);        // enable, TX, RX, resync, flush both FIFOs
}

static void connect(uint32_t crc) {
    uint32_t div115 = (g_rd32(AHB_UART_BASE) >> 16) & 0x3ff;
    for (;;) {
        put_str("RC1 clk="); put_hex(SYS_CLK_HZ, 8);
        put_str(" psram=");  put_hex(psram_ok, 1);
        put_str(" crc=");    put_hex(crc, 8);
        put_str("\n");
        int c = uart_rx_timeout(SYS_CLK_HZ);          // repeats once a second until answered
        if (c == 'Z') reboot_to_rom();
        if (c != 'G') continue;
        int div = uart_rx_timeout(SYS_CLK_HZ / 10);
        if (div < 0) continue;
        set_baud_div(div);
        g_delay_ms(60);                               // the PC changes its rate too
        for (int i = 0; i < LINK_TEST; i++) uart_tx(i);
        if (uart_rx_timeout(SYS_CLK_HZ / 2) == 'K') return;
        set_baud_div(div115);
    }
}

int main(void) {
    init_uart();
    pads_init();
    window_flash();
    uint32_t crc = MEM32[3];
    tex_levels = MEM32[4];
    tex_has128 = MEM32[5];
    // flash_writer.c left the marker only if the PSRAM works and is filled
    if (qspi_psram_enter_qpi()) {
        window_psram();
        psram_ok = MEM32[0] == (PACK_READY ^ crc);
    }
    connect(crc);
    use_textures(psram_ok);

    rc_scene_t s = { 0, 8 * 4096, 8 * 4096, 300, 0, 0, 14000 };
    int32_t  spin = 24, ax = 2;                       // per frame, 4096 = one turn
    bool     pause = false, pan = true;
    uint32_t frame = 0, t0 = g_cycles();
    uint32_t old[RC_W / 4];

    for (;;) {
        uint8_t levels = tex_levels;
        if (!use_psram) tex_levels = 1;
        rc_frame(&s);
        for (int y = 0; y < RC_H; y++) {
            rc_row(line, y);
            // Every row is sent whole once in 32 frames, so that a lost
            // packet cannot spoil the picture for long
            const uint8_t *ref = 0;
            if (use_psram) {
                volatile uint32_t *prev = &MEM32[(PREV_FRAME + y * RC_W) / 4];
                if (frame > 0 && ((y + frame) & 31)) {
                    for (int i = 0; i < RC_W / 4; i++) old[i] = prev[i];
                    ref = (const uint8_t *)old;
                }
                PUMP();
                for (int i = 0; i < RC_W / 4; i++) prev[i] = ((uint32_t *)line)[i];
                PUMP();
            }
            pkt_send(y, encode(pkt[cur] + 3, ref));
        }
        tex_levels = levels;

        uint32_t t1 = g_cycles(), dt = t1 - t0;
        uint8_t *p = pkt[cur] + 3;
        t0 = t1;
        *p++ = frame; *p++ = frame >> 8;
        for (int i = 0; i < 4; i++) *p++ = dt >> (8 * i);
        *p++ = use_psram | (psram_ok << 1) | (pause << 2);
        pkt_send(240, 7);
        frame++;

        uint32_t btn = gpio_in() >> 16;               // U, L, R, D
        int key = uart_has_rx() ? uart_rx() : 0;
        if (key == '+' || (btn & 4)) spin += 4;
        if (key == '-' || (btn & 2)) spin -= 4;
        if (key == ']' || (btn & 1)) s.dist -= 400;
        if (key == '[' || (btn & 8)) s.dist += 400;
        if (key == 'a') ax = ax == 2 ? 9 : ax == 9 ? 0 : 2;
        if (key == 'c') pan = !pan;
        if (key == 'p') pause = !pause;
        if (key == 'f' && psram_ok) { use_textures(!use_psram); frame = 0; }
        if (key == 'Z') { while (tx_p != tx_end) PUMP(); reboot_to_rom(); }
        if (s.dist < 11000) s.dist = 11000;
        if (s.dist > 40000) s.dist = 40000;
        if (spin > 200) spin = 200;
        if (spin < -200) spin = -200;
        if (!pause) {
            s.ay += spin;
            s.ax += ax * spin / 8;
            s.az += ax * spin / 24;
            if (pan) {
                s.yaw += 5;
                s.px = 8 * 4096 + (rc_cos(s.yaw * 2) >> 1);
                s.py = 8 * 4096 + (rc_sin(s.yaw * 2) >> 1);
            }
        }
    }
}
