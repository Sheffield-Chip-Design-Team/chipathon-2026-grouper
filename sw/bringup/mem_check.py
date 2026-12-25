#!/usr/bin/env python3
"""Check the ROM and the RAM of a die through the ROM bootloader.

    sw/bringup/mem_check.py --port /dev/ttyUSB0 [--clk-hz 10000000] [--hold 60]

The chip must be at the bootloader prompt (after rst_n, before any 'B').

ROM   reads the whole 1 KiB window and compares it with sw/boot/boot.hex
      followed by zeros: the image the layout was hardened with.
RAM   writes and reads back 0x4000_0000-0x4000_1fef (the top 16 bytes are the
      bootloader's own stack) with four patterns: each word's own address, its
      inverse, 0x55555555 and 0xaaaaaaaa. The address patterns find a stuck or
      shorted address line; the last pair finds stuck data bits. Failures are
      reported by SRAM macro: the RAM is two 4 KiB banks of four byte lanes.
--hold N   leaves the last pattern in the RAM for N seconds and reads it again.

Exit status 0 when everything matches.
"""
import argparse
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO))
sys.path.insert(0, str(REPO / "sw" / "scripts"))

from hw.tb.tb_utils import bootloader  # noqa: E402
import load_fw  # noqa: E402

ROM_WORDS = 256
RAM_WORDS = bootloader.RAM_USABLE // 4
CHUNK = 64
PATTERNS = {
    "address": lambda i: bootloader.RAM_BASE + 4 * i,
    "~address": lambda i: ~(bootloader.RAM_BASE + 4 * i) & 0xFFFFFFFF,
    "0x55555555": lambda i: 0x55555555,
    "0xaaaaaaaa": lambda i: 0xAAAAAAAA,
}


def read(link, addr, count):
    words = []
    for start in range(0, count, CHUNK):
        words += load_fw.read_back(link, addr + 4 * start, min(CHUNK, count - start))
    return words


def write(link, addr, words):
    for start, chunk in bootloader.chunks(words, CHUNK):
        link.write(bootloader.frame_write(addr + 4 * start, chunk))
        link.flush()
        read(link, addr + 4 * start, 1)          # a reply paces the writes: 'W' sends none


def report(name, want, got):
    """Print mismatches grouped by macro; return how many words differ."""
    bad = [(i, w, g) for i, (w, g) in enumerate(zip(want, got)) if w != g]
    if not bad:
        print(f"  {name:12s} ok")
        return 0
    macros = {}
    for i, w, g in bad:
        for lane in range(4):
            if (w ^ g) >> (8 * lane) & 0xFF:
                key = f"bank {i // 1024} lane {lane}"
                macros[key] = macros.get(key, 0) + 1
    i, w, g = bad[0]
    print(f"  {name:12s} {len(bad)} words differ; first at {bootloader.RAM_BASE + 4 * i:#010x}: "
          f"wrote {w:08x}, read {g:08x}; by macro: {macros}")
    return len(bad)


# A 3.3 V signal into an unpowered or low-VDD chip feeds its supply through the
# pad diodes: the SRAMs would never see the test voltage. So isolate first and
# reconnect last. BU-822 in docs/guide/bring-up-plan.md.
RETENTION_STEPS = (
    "Jumper rst_n to VSS and leave it there",
    "Stop the clock, disconnect it and tie clk to VSS",
    "Disconnect uart_tx and uart_rx at the board, tie uart_rx to VSS; take off the debug probe and any PMOD",
    "Lower VDD to the test voltage, read it at the chip, wait 10 s, then set VDD back to 3.3 V",
    "With VDD at 3.3 V: reconnect the clock and the UART, then take the jumper off rst_n",
)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", required=True)
    parser.add_argument("--clk-hz", type=float, default=10e6)
    parser.add_argument("--baud", type=int, help="default clk-hz / 520")
    parser.add_argument("--hold", type=float, default=0, help="seconds to hold the last pattern")
    parser.add_argument("--retention", action="store_true",
                        help="only the retention test: write, then wait while you lower and restore the supply in reset")
    args = parser.parse_args(argv)
    link = load_fw.open_port(args.port, args.baud or round(args.clk_hz / 520), 5.0)
    load_fw.wait_for_greeting(link, 5.0)
    failures = 0

    if args.retention:
        want = [(i * 0x9E3779B1 ^ 0x5AA5C33C) & 0xFFFFFFFF for i in range(RAM_WORDS)]
        write(link, bootloader.RAM_BASE, want)
        failures += report("before", want, read(link, bootloader.RAM_BASE, RAM_WORDS))
        for step in RETENTION_STEPS:
            input(f"  {step}, then press Enter ")
        volts = input("  Lowest VDD measured at the chip, in volts: ").strip()
        link.reset_input_buffer()
        load_fw.wait_for_greeting(link, 5.0)
        failures += report("after", want, read(link, bootloader.RAM_BASE, RAM_WORDS))
        print(f"{'PASS: kept' if not failures else 'FAIL: lost'} at VDD = {volts or 'not recorded'} V")
        return 1 if failures else 0

    with open(REPO / "sw" / "boot" / "boot.hex") as handle:
        image = [int(line, 16) for line in handle if line.strip()]
    want = image + [0] * (ROM_WORDS - len(image))
    got = read(link, 0x0, ROM_WORDS)
    differ = sum(w != g for w, g in zip(want, got))
    print(f"ROM: {len(image)} image words + {ROM_WORDS - len(image)} zero words: "
          + ("ok" if not differ else f"{differ} words differ"))
    failures += differ

    print(f"RAM: {RAM_WORDS} words from {bootloader.RAM_BASE:#010x}")
    for name, pattern in PATTERNS.items():
        want = [pattern(i) for i in range(RAM_WORDS)]
        write(link, bootloader.RAM_BASE, want)
        failures += report(name, want, read(link, bootloader.RAM_BASE, RAM_WORDS))
    if args.hold:
        time.sleep(args.hold)
        failures += report(f"after {args.hold:g} s", want, read(link, bootloader.RAM_BASE, RAM_WORDS))
    print("PASS" if not failures else "FAIL")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
