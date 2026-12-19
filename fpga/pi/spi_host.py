#!/usr/bin/env python3
"""SPI host for the GrouperSoC SPI slave (firmware: sw/tests/test_arty_spi_slave.c).

Per exchange: write 4 random bytes to INBOX, poll STATUS for REPLY_READY, read
OUTBOX and check it is the complement. A doorbell ends each rate.
usage: spi_host.py [exchanges per rate]
"""
import os
import sys
import time

import spidev

RATES = [100_000, 500_000, 1_000_000, 2_000_000, 4_000_000]  # spec: <= HCLK/10
N = int(sys.argv[1]) if len(sys.argv) > 1 else 200

spi = spidev.SpiDev()
spi.open(0, 0)
spi.mode = 0


def status():
    return spi.xfer2([0x00, 0x00])[0]


for rate in RATES:
    spi.max_speed_hz = rate
    bad_status = no_reply = bad_data = 0
    start = time.time()
    for _ in range(N):
        word = list(os.urandom(4))
        spi.xfer2([0x84] + word)
        for _ in range(20):
            s = status()
            if s & 0x01:
                break
        bad_status += (s >> 4) != 0xA
        if not s & 0x01:
            no_reply += 1
            continue
        got = spi.xfer2([0x08, 0, 0, 0, 0])[1:]
        bad_data += got != [b ^ 0xFF for b in word]
    took = time.time() - start
    spi.xfer2([0x81, 0x01])  # doorbell: the board prints its counts
    time.sleep(0.3)
    ok = not (bad_status or no_reply or bad_data)
    print(f"{rate // 1000:5d} kHz: {'PASS' if ok else 'FAIL'}  {N} exchanges, "
          f"bad_status={bad_status} no_reply={no_reply} bad_data={bad_data} "
          f"({took:.1f}s)", flush=True)
spi.close()
