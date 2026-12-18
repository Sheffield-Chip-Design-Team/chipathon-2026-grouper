#define _GNU_SOURCE
// Bit-banged SPI mode-0 slave for a Raspberry Pi 3 (BCM2837), emulating the
// subset of the APS6404L SPI command set that GrouperSoC's SPI master uses:
//   0x02 + 24-bit addr + data   write      0x03 + addr + data   read
//   0x0B + addr + 8 dummy + data fast read  0x66/0x99/0x35 command-only (ignored)
// Pins (Arty ChipKit SPI header): CS=GPIO8 SCK=GPIO11 MOSI=GPIO10 (inputs),
//                                 MISO=GPIO9 (output). Keep SoC SCK <= ~100 kHz.
// build: gcc -O2 -o spi_slave_psram spi_slave_psram.c ; run: ./spi_slave_psram [seconds]
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <time.h>
#include <sched.h>
#include <sys/mman.h>
#include <unistd.h>

#define CS 8
#define MISO 9
#define MOSI 10
#define SCK 11
static volatile uint32_t *g;
static volatile int stop;
static void onsig(int s){ (void)s; stop = 1; }
static void fsel(int pin, int fn){ int r = pin/10, sh = (pin%10)*3; g[r] = (g[r] & ~(7u<<sh)) | ((uint32_t)fn<<sh); }
#define LEV() (g[13])
#define BIT(l,p) (((l)>>(p))&1u)

int main(int argc, char **argv) {
    int secs = argc > 1 ? atoi(argv[1]) : 30;
    int fd = open("/dev/gpiomem", O_RDWR|O_SYNC);
    if (fd < 0) { perror("gpiomem"); return 1; }
    g = mmap(0, 4096, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
    { cpu_set_t cs; CPU_ZERO(&cs); CPU_SET(3, &cs); sched_setaffinity(0, sizeof cs, &cs); }
    signal(SIGINT, onsig); signal(SIGTERM, onsig);
    fsel(CS,0); fsel(SCK,0); fsel(MOSI,0); fsel(MISO,1);
    g[10] = 1u<<MISO;                      // GPCLR0: MISO low
    static uint8_t mem[1<<16]; memset(mem, 0xFF, sizeof mem);
    time_t end = time(0) + secs;
    printf("slave ready (CS=%u SCK=%u MOSI=%u)\n", BIT(LEV(),CS), BIT(LEV(),SCK), BIT(LEV(),MOSI)); fflush(stdout);
    int active = 0, nbits = 0, hdr = 8; uint8_t op = 0, sh = 0; uint32_t addr = 0, daddr = 0;
    uint32_t prev = LEV(); int txns = 0;
    unsigned long spin = 0; static uint8_t lo[256]; static uint32_t la[256]; static int lb[256];
    while (!stop) {
        if ((++spin & 0xFFFFF) == 0 && time(0) >= end) break;
        uint32_t l = LEV();
        if (BIT(l,CS) == 0 && BIT(prev,CS)) { active = 1; nbits = 0; hdr = 8; op = 0; addr = 0; sh = 0; }
        if (BIT(l,CS) == 1 && BIT(prev,CS) == 0 && active) {
            active = 0; g[10] = 1u<<MISO; txns++;
            if (txns <= 256) { lo[txns-1]=op; la[txns-1]=addr; lb[txns-1]=nbits; }   // print later: printf would miss edges
        }
        if (active && BIT(l,SCK) && !BIT(prev,SCK)) {           // rising: sample MOSI
            int b = BIT(l,MOSI); nbits++;
            if (nbits <= 8) { op = (op<<1)|b; if (nbits == 8) hdr = (op==0x02||op==0x03) ? 32 : (op==0x0B ? 40 : 8); }
            else if (nbits <= 32 && hdr > 8) addr = (addr<<1)|b;
            else if (nbits > hdr && op == 0x02) { sh = (sh<<1)|b;
                if (((nbits-hdr) & 7) == 0) { mem[(addr + (nbits-hdr)/8 - 1) & 0xFFFF] = sh; } }
        }
        if (active && !BIT(l,SCK) && BIT(prev,SCK)) {           // falling: drive MISO
            if ((op==0x03||op==0x0B) && nbits >= hdr) {
                int idx = nbits - hdr; uint8_t d = mem[(addr + idx/8) & 0xFFFF];
                if ((d >> (7 - (idx&7))) & 1) g[7] = 1u<<MISO; else g[10] = 1u<<MISO;
            }
        }
        prev = l;
    }
    // restore SPI0 alt0 on 9-11, CE0 output
    fsel(MISO,4); fsel(MOSI,4); fsel(SCK,4); fsel(CS,1);
    for (int i = 0; i < txns && i < 256; i++) printf("txn %d: op=0x%02x addr=0x%06x bits=%d\n", i+1, lo[i], la[i], lb[i]);
    printf("done, %d transactions\n", txns);
    return 0;
}
