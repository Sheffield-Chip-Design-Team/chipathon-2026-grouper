#!/usr/bin/env python3
"""Reset soak: back to the bootloader at random moments, load, run, check every line.

    openocd -f <adapter>.cfg -f sw/bringup/openocd/grouper.cfg      # leave it running
    sw/bringup/soak.py --port /dev/ttyUSB0 [--cycles 40] [--clk-hz 10000000]

Each cycle writes 0 to the bank switch over JTAG (through OpenOCD's Tcl port),
which resets the CPU into the ROM bootloader, often in the middle of a line;
waits for "hi"; loads sw/tests/test_soak.c over the UART with read-back; boots
it; and lets it print for a random time. Every line must carry the next
counter, from 0, and the right checksum.

It covers the CPU reset and the bank switch both ways, not rst_n (BU-304) or
power cycles (BU-305). It changes no supply, clock or pad. Exit status 0 when
every cycle passes; Ctrl-C stops it and still prints the count.
"""
import argparse
import random
import re
import socket
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO))
sys.path.insert(0, str(REPO / "sw" / "scripts"))
sys.path.insert(0, str(REPO / "sw" / "bringup"))

from hw.tb.tb_utils import bootloader  # noqa: E402
import load_fw  # noqa: E402

BANK_SWITCH = 0x7FFFFFFC
MASK = 0xFFFFFFFF
LINE = re.compile(rb"SOAK (\d+) ([0-9a-f]{8})")


def golden(n):
    """The checksum test_soak.c prints on line n."""
    x, total = (0x1234567 + n) & MASK, 0
    for i in range(64):
        total += x ^ (i * 2654435761 & MASK)
        x = (x * 1103515245 + 12345) & MASK
    return (total + (n * 977 & MASK) // 13 + (n * 31 & MASK) % 7) & MASK


def check(out):
    """(lines, problem or None) for what one run printed. The reset, or the end
    of the listening time, may cut the last line."""
    lines = out.split(b"\n")[:-1]
    if len(lines) < 3:
        return len(lines), f"only {len(lines)} whole lines: {out[:80]!r}"
    for n, line in enumerate(lines):
        m = LINE.fullmatch(line.rstrip(b"\r"))
        if not m or int(m[1]) != n or int(m[2], 16) != golden(n):
            return n, f"line {n} is {line[:60]!r}, expected 'SOAK {n} {golden(n):08x}'"
    return len(lines), None


def openocd(port, command):
    """One command through OpenOCD's Tcl port. Raises RuntimeError on a Tcl error."""
    wrapped = f"if {{[catch {{{command}}} r]}} {{return \"ERR $r\"}} else {{return \"OK $r\"}}"
    with socket.create_connection(("127.0.0.1", port), timeout=10) as sock:
        sock.sendall(wrapped.encode() + b"\x1a")
        reply = b""
        while not reply.endswith(b"\x1a"):
            chunk = sock.recv(4096)
            if not chunk:
                break
            reply += chunk
    text = reply.rstrip(b"\x1a").decode(errors="replace")
    if not text.startswith("OK"):
        raise RuntimeError(f"openocd: {command}: {text[4:] or 'no reply'}")
    return text[3:]


def read_until(link, text, timeout):
    end, seen = time.monotonic() + timeout, b""
    while text not in seen and time.monotonic() < end:
        seen += link.read(1)
    return seen


def cycle(link, words, tcl_port, seconds):
    """One reset, load and run. Returns (lines, problem or None)."""
    openocd(tcl_port, f"mww {BANK_SWITCH:#x} 0")
    seen = read_until(link, b"hi\n", 2.0)
    if b"hi\n" not in seen:
        return 0, f"no 'hi' after the reset, got {seen[-60:]!r}"
    try:
        load_fw.load(link, words, bootloader.RAM_BASE, verify=True, quiet=True, dump=False)
    except SystemExit as stop:
        return 0, f"load: {stop}"
    link.reset_input_buffer()
    link.write(bootloader.frame_boot())
    link.flush()
    end, out = time.monotonic() + seconds, b""
    while time.monotonic() < end:
        out += link.read(max(1, link.in_waiting))
    return check(out)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", required=True)
    parser.add_argument("--cycles", type=int, default=40)
    parser.add_argument("--clk-hz", type=float, default=10e6)
    parser.add_argument("--baud", type=int, help="default clk-hz / 520")
    parser.add_argument("--seed", type=int, default=1, help="of the random run times")
    parser.add_argument("--tcl-port", type=int, default=6666, help="OpenOCD's (default 6666)")
    parser.add_argument("--image", type=Path, help="a built test_soak .bin; default: build it")
    args = parser.parse_args(argv)
    if args.cycles < 1:
        parser.error("--cycles must be at least 1")

    image = args.image
    if image is None:
        import run_bench
        out = REPO / "build" / "bench" / "soak"
        out.mkdir(parents=True, exist_ok=True)
        image = run_bench.build("soak", out)
    words = bootloader.image_words(image)
    bootloader.check_image(words, bootloader.RAM_BASE)
    try:
        openocd(args.tcl_port, "targets")
    except (OSError, RuntimeError) as err:
        raise SystemExit(f"OpenOCD is not answering on port {args.tcl_port}: {err}")
    link = load_fw.open_port(args.port, args.baud or round(args.clk_hz / 520), 2.0)
    link.timeout = 0.5

    # Resume it here as well: grouper.cfg leaves the hart as it found it
    rng, passed, done, total = random.Random(args.seed), 0, 0, 0
    try:
        openocd(args.tcl_port, "if {[[target current] curstate] eq \"halted\"} {resume}")
        for n in range(args.cycles):
            seconds = rng.uniform(0.3, 1.5)
            try:
                lines, problem = cycle(link, words, args.tcl_port, seconds)
            except (OSError, RuntimeError) as err:
                lines, problem = 0, str(err)
            done += 1
            passed += problem is None
            total += lines
            print(f"cycle {n + 1:3d}: {lines:3d} lines in {seconds:.2f} s  {problem or 'ok'}", flush=True)
    except KeyboardInterrupt:
        print("\nstopped")
    print(f"{'PASS' if done and passed == done == args.cycles else 'FAIL'}: "
          f"{passed} of {args.cycles} cycles, {total} lines checked")
    return 0 if passed == args.cycles else 1


if __name__ == "__main__":
    sys.exit(main())
