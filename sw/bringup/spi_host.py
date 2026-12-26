#!/usr/bin/env python3
"""Raspberry Pi as the SPI host of the chip's SPI slave (BU-837). Runs on the Pi.

    python3 spi_host.py [--clk-hz 10000000] [--exchanges 5000]

The chip runs sw/tests/test_spi_s_host.c and has printed "SPI SLAVE READY".
Copy this one file to the Pi; it needs spidev and RPi.GPIO there.

    Pi pin 24 GPIO8  CE0   -> SS   (pad 0)      Pi pin 23 GPIO11 SCLK -> SCK  (pad 1)
    Pi pin 19 GPIO10 MOSI  -> MOSI (pad 2)      Pi pin 21 GPIO9  MISO <- MISO (pad 3)
    Pi pin 22 GPIO25       <- ATTN (pad 15)     Pi pin 25        GND

The Pi drives CE0, SCLK and MOSI whenever it is on, so on a die they go through
the board's buffers, which are off until VDD is up. Never wire a Pi straight to a
die. Its 5 V pins (2 and 4) go nowhere.

Each exchange writes four random bytes, waits for ATTN, reads the reply, which
must be their complement, and checks that ATTN drops. The specified limit is
clk / 10: rates up to it must pass, and the ones above only show the margin.
Exit status 0 when every rate within the limit passes.
Protocol: docs/blocks/spi_s/. From Timothy Newman's Arty test.
"""
import argparse
import os
import sys
import time

ATTN = 25
RATES = [100_000, 500_000, 1_000_000, 1_500_000, 2_000_000, 2_500_000]
COUNTS = ("bad_status", "no_reply", "bad_data", "no_attn", "attn_stuck")


def exchange(xfer, wait_attn, word, count):
    """One message and its reply. xfer(bytes) returns the bytes clocked in."""
    xfer([0x84] + word)                         # write INBOX
    count["no_attn"] += not wait_attn(1)
    status = xfer([0x00, 0x00])[0]
    count["bad_status"] += (status >> 4) != 0xA
    if not status & 0x01:
        count["no_reply"] += 1
        return
    reply = list(xfer([0x08, 0, 0, 0, 0]))[1:]   # read OUTBOX
    count["bad_data"] += reply != [b ^ 0xFF for b in word]
    count["attn_stuck"] += not wait_attn(0)


def run(xfer, wait_attn, exchanges):
    count = dict.fromkeys(COUNTS, 0)
    for _ in range(exchanges):
        exchange(xfer, wait_attn, list(os.urandom(4)), count)
    xfer([0x81, 0x01])                          # doorbell: the chip prints its counts
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--clk-hz", type=float, default=10e6)
    parser.add_argument("--exchanges", type=int, default=5000, help="per rate")
    args = parser.parse_args()
    if args.exchanges < 1:
        parser.error("--exchanges must be at least 1")

    import RPi.GPIO as GPIO
    import spidev

    GPIO.setmode(GPIO.BCM)
    GPIO.setup(ATTN, GPIO.IN, pull_up_down=GPIO.PUD_DOWN)
    spi = spidev.SpiDev()
    spi.open(0, 0)
    spi.mode = 0

    def wait_attn(level, timeout=0.01):
        end = time.monotonic() + timeout
        while GPIO.input(ATTN) != level:
            if time.monotonic() > end:
                return False
        return True

    ok = True
    try:
        for rate in RATES:
            spi.max_speed_hz = rate
            count = run(spi.xfer2, wait_attn, args.exchanges)
            time.sleep(0.3)
            clean, required = not any(count.values()), rate <= args.clk_hz / 10
            ok &= clean or not required
            print(f"{rate // 1000:5d} kHz asked: {'PASS' if clean else 'FAIL'}"
                  f"{'' if required else ' (above clk/10)'}  "
                  + " ".join(f"{k}={v}" for k, v in count.items()), flush=True)
    finally:
        spi.close()
        GPIO.cleanup()
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
