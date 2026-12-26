#!/usr/bin/env python3
"""Run the sw/tests firmware on a real die and record a verdict for each test.

For every test: build it, put the chip back in the ROM bootloader, load the
image over the UART (every block read back), boot it, play the host's side of
the test, and wait for the firmware's TEST_RESULT line. The transcript of every
test and a summary CSV go to --log-dir.

    sw/bringup/run_bench.py --port /dev/ttyUSB0 --suite core --fixture A --die D01
    sw/bringup/run_bench.py --port /dev/ttyUSB0 --clk-hz 8000000 --tests fibonnaci,uart_irq --fixture A
    sw/bringup/run_bench.py --list

Baud. The ROM and the test firmware both use 520 clocks per bit, so the host
baud is f_clk / 520 whatever the clock (--clk-hz). The firmware's divider is
computed for a 10 MHz clock (SYS_CLK_HZ in sw/src/config.h), so images are
always built with --baud 19231: do not pass the baud in use to build_fw.sh at
another clock, or the image comes up at a third rate.

Reset. Each test starts from rst_n, which is the only way back to the
bootloader after a bank switch (apart from JTAG):
    --reset manual   ask the operator to press the button (default)
    --reset rts|dtr  pulse that modem line low; wire it to rst_n through the
                     button's pull-up (open drain or a series diode)
    --reset none     the chip is already at the bootloader (single test only)

Suites name the board fixture they need (docs/guide/bring-up-plan.md):
    core    nothing on the GPIO pads, pull-downs on pads 8-15
    spim    APS6404L on pads 4-7
    qspi    APS6404L on pads 8-14, pull-ups on 9 and 10
    loop    1 kOhm links 4-0, 5-1, 6-2, 3-7, 15-16, pull-ups on those nets
    pmod    the QSPI PMOD on pads 8-14; erases one flash sector
Name the fitted fixture with --fixture; a test that does not belong on it is refused.

Soak. --hours 8 repeats the tests until the time is up and carries on past a
failure. It needs --reset rts or dtr. Every result is a row in summary.csv; the
transcript is kept for the first pass and for anything that did not pass.

By hand. --hand NAME loads one program and leaves it running, with a console:
type a line to send it, an empty line to leave. The chip keeps running after.
    power_modes   steady loads for current readings (BU-812): i a m r w, x ends
    spi_s_host    the SPI slave for an external host (BU-837)
"""

import argparse
import csv
import datetime
import os
import re
import subprocess
import sys
import threading
import time
import zlib
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO))
sys.path.insert(0, str(REPO / "sw" / "scripts"))

from hw.tb.tb_utils import bootloader  # noqa: E402
import load_fw  # noqa: E402

CLOCKS_PER_BIT = 520          # the ROM's divider and the firmware's at --baud 19231
FW_BUILD_BAUD = 19231         # 10 MHz / 520
ROM_WINDOW_WORDS = 256

# Host side of each test: (text to wait for, what to do then). A string is sent
# as it is; a callable gets the Bench. Tests not listed only have to reach
# TEST_RESULT on their own. Mirrors score_firmware() in hw/tb/top/test_soc.py.
def _frame_error(bench):
    """A character with its stop bit low: the UART error interrupt's source."""
    bench.link.send_break(duration=12.0 * CLOCKS_PER_BIT / bench.clk_hz)


def _raise_gpio17(bench):
    bench.operator("press and hold the gpio_17 button (BTNL on the Nexys), then press Enter")


HOST = {
    "uart_echo": [("TEST_BEGIN: uart_echo", "World\n"), ("Hello World!", "exit\n"), ("Bye!", None)],
    "uart_irq": [("irq: send", "IRQ!")],
    "irq_sources": [("irq_sources: send", "A"), (None, _frame_error), (None, _raise_gpio17)],
}

SUITES = {
    "core": ["hello_world", "fibonnaci", "stdlib_mem", "stdlib_str", "stdlib_strtoul",
             "stdlib_fmt_conv", "stdlib_fmt_width", "uart_echo", "uart_irq", "rom_oob",
             "bus_fault", "gpio_regs"],
    "spim": ["spi_m", "reset_inflight"],
    "qspi": ["qspi", "qspi_mem", "qspi_xip", "qspi_bench"],
    "pmod": ["qspi_pmod"],                             # erases one sector of the PMOD's flash
    "loop": ["spi_s_loop", "irq_sources"],
}
# Tests whose TEST_RESULT line carries a name other than the file's.
REPORTS_AS = {"fibonnaci": "fibonacci", "hello_world": "hi Mohammad"}
# Tests with no G_CHECK: they pass with (0/0).
NO_CHECKS = {"hello_world", "uart_echo", "power_modes"}
# The board fixture each suite is safe on. gpio_regs drives pads 8-15, so with
# the PMOD fitted it would select both memories and fight them on the data lines.
FIXTURE = {"core": "A", "loop": "B", "spim": "C", "qspi": "D", "pmod": "D"}
# Loaded with --hand: a person or another host does the test.
HAND = {"power_modes": "A", "spi_s_host": "A"}
# Not run here: gpio_echo (needs a pattern generator on pads 0-7), gpio_sync
# (the testbench times pad edges against the clock) and qspi_dbg (it gives a
# scripted JTAG session 200 ms; BU-710 does the same check by hand).


class Bench:
    def __init__(self, link, clk_hz, reset, log):
        self.link, self.clk_hz, self.reset_mode, self.log = link, clk_hz, reset, log
        self.seen = ""

    def operator(self, what):
        input(f"    >> {what}: ")

    def reset(self):
        if self.reset_mode == "manual":
            self.operator("press and release rst_n, then press Enter")
        elif self.reset_mode in ("rts", "dtr"):
            setattr(self.link, self.reset_mode, True)     # asserted = line low
            time.sleep(0.05)
            setattr(self.link, self.reset_mode, False)
            time.sleep(0.05)                              # the greeting is ~2 ms after release

    def _read_until(self, done, what, timeout):
        """Read until done() is true. Serial reads end anywhere, not at line ends."""
        deadline = time.monotonic() + timeout
        while not done():
            if time.monotonic() > deadline:
                raise TimeoutError(f"no {what} within {timeout:.0f} s; last received {self.seen[-60:]!r}")
            chunk = self.link.read(64)
            if chunk:
                piece = chunk.decode("ascii", errors="replace")
                self.seen += piece
                self.log.write(piece)
                self.log.flush()

    def wait_for(self, text, timeout):
        """Read until `text` arrives, and drop everything up to its end."""
        self._read_until(lambda: text in self.seen, repr(text), timeout)
        self.seen = self.seen[self.seen.index(text) + len(text):]

    def wait_line(self, text, timeout):
        """Read until the line holding `text` is complete. Returns it from `text` on."""
        self._read_until(lambda: "\n" in self.seen[self.seen.find(text):] if text in self.seen else False,
                         f"complete {text!r} line", timeout)
        line, self.seen = self.seen[self.seen.index(text):].split("\n", 1)
        return line.strip()


def judge(name, line):
    """The verdict of a complete TEST_RESULT line, and why if it is not a pass."""
    match = re.fullmatch(r"TEST_RESULT: (PASS|FAIL) \((\d+)/(\d+)\) \[(.*)\]", line)
    if not match:
        return "FAIL", "garbled result line; "
    word, passed, total, reported = match[1], int(match[2]), int(match[3]), match[4]
    if reported != REPORTS_AS.get(name, name):
        return "FAIL", f"result is from {reported!r}, not {name}; "
    if word == "FAIL" or passed != total:
        return "FAIL", ""
    if total == 0 and name not in NO_CHECKS:
        return "FAIL", "no checks ran; "
    return "PASS", ""


def rom_crc():
    """CRC-32 of the ROM window as the die holds it: the committed image, then zeros."""
    with open(REPO / "sw" / "boot" / "boot.hex") as handle:
        image = [int(line, 16) for line in handle if line.strip()]
    words = image + [0] * (ROM_WINDOW_WORDS - len(image))
    return zlib.crc32(b"".join(w.to_bytes(4, "little") for w in words))


def build(name, out_dir):
    """Build one test for RAM; return the image path. Raises on a build failure."""
    env = dict(os.environ, FW_TEST=name)
    done = subprocess.run(
        [str(REPO / "sw" / "scripts" / "build_fw.sh"), "--link", "ram",
         "--baud", str(FW_BUILD_BAUD), "--no-disasm"],
        cwd=REPO, env=env, capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError("build failed:\n" + done.stdout[-600:] + done.stderr[-600:])
    image = out_dir / f"{name}.bin"
    image.write_bytes((REPO / "sw" / "build" / "firmware.bin").read_bytes())
    elf = REPO / "sw" / "build" / "firmware.elf"
    if elf.exists():                                   # for the debugger
        (out_dir / f"{name}.elf").write_bytes(elf.read_bytes())
    return image


def find_image(args, name, out):
    """The image to load: prebuilt, already built in this run, or built now."""
    if args.images:
        return Path(args.images) / f"{name}.bin"
    image = out / f"{name}.bin"
    return image if image.exists() else build(name, out)


def start(bench, image):
    """Reset, load and boot one image. Returns why it failed, or None."""
    words = bootloader.image_words(str(image))
    bootloader.check_image(words, bootloader.RAM_BASE)
    bench.seen = ""
    bench.reset()
    bench.link.timeout = 5.0                           # a 64-word read-back is one read() call
    try:
        load_fw.wait_for_greeting(bench.link, 5.0)
        load_fw.load(bench.link, words, bootloader.RAM_BASE, verify=True, quiet=True, dump=False)
    except SystemExit as exc:                          # load_fw reports through SystemExit
        return f"greeting or read-back failed ({exc}); see the console output"
    finally:
        bench.link.timeout = 0.2
    bench.link.reset_input_buffer()
    bench.link.write(bootloader.frame_boot())
    bench.link.flush()
    return None


def console(bench):
    """Show what the chip prints and send what the operator types."""
    done = threading.Event()

    def show():
        while not done.is_set():
            text = bench.link.read(64).decode("ascii", errors="replace")
            bench.log.write(text)
            print(text, end="", flush=True)

    reader = threading.Thread(target=show, daemon=True)
    reader.start()
    try:
        while line := input().strip():
            bench.link.write(line.encode())
            bench.link.flush()
    except (KeyboardInterrupt, EOFError):
        pass
    finally:
        done.set()
        reader.join(2)


def run_one(bench, name, image, timeout):
    """Load and run one image. Returns (verdict, detail)."""
    problem = start(bench, image)
    if problem:
        return "LOAD_FAIL", problem
    detail, crc_bad = "", False
    try:
        for wait, action in HOST.get(name, []):
            if wait:
                bench.wait_for(wait, timeout)
            if callable(action):
                action(bench)
            elif action:
                bench.link.write(action.encode())
                bench.link.flush()
        if name == "rom_oob":
            line = bench.wait_line("rom_crc:", timeout)
            if line != f"rom_crc: {rom_crc():08x}":
                crc_bad = True
                detail = f"ROM CRC line {line!r}, expected {rom_crc():08x}; "
        if name == "qspi_bench":
            detail = bench.wait_line("bench ram:", timeout) + "; " + bench.wait_line("bench psram:", timeout) + "; "
        line = bench.wait_line("TEST_RESULT:", timeout)
    except TimeoutError as exc:
        return "TIMEOUT", detail + str(exc)
    verdict, why = judge(name, line)
    return ("FAIL" if crc_bad else verdict), detail + why + line


def fixture_problem(names, fixture):
    """Why these tests must not run on this fixture, or None."""
    if not fixture:
        return "say which fixture is on the board with --fixture (docs/guide/bring-up-plan.md, Board fixtures)"
    for name in names:
        needs = {FIXTURE[suite] for suite, tests in SUITES.items() if name in tests}
        if name in HAND:
            return f"{name} has no verdict of its own: load it with --hand {name}"
        if not needs:
            return f"{name}: not a bench test"
        if fixture not in needs:
            return f"{name} needs fixture {'/'.join(sorted(needs))}, not {fixture}: power off before changing it"
    return None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0],
                                     formatter_class=argparse.RawDescriptionHelpFormatter,
                                     epilog=__doc__.split("\n\n", 1)[1])
    parser.add_argument("--port", help="serial port, e.g. /dev/ttyUSB0")
    parser.add_argument("--clk-hz", type=float, default=10e6, help="clock on the clk pad (default 10 MHz)")
    parser.add_argument("--baud", type=int, help="host baud; default clk-hz / 520")
    parser.add_argument("--suite", choices=sorted(SUITES), help="run the tests one fixture supports")
    parser.add_argument("--tests", help="comma-separated test names (instead of --suite)")
    parser.add_argument("--fixture", choices=sorted(set(FIXTURE.values())),
                        help="the fixture that is on the board now: look before you type it")
    parser.add_argument("--reset", choices=("manual", "rts", "dtr", "none"), default="manual")
    parser.add_argument("--die", default="unnamed", help="die or board label for the log")
    parser.add_argument("--note", default="", help="free text for the log: supply, temperature")
    parser.add_argument("--log-dir", default=str(REPO / "build" / "bench"))
    parser.add_argument("--images", help="directory of prebuilt <test>.bin files; skips the build")
    parser.add_argument("--timeout", type=float, default=30.0, help="seconds per wait (default 30)")
    parser.add_argument("--hours", type=float, default=0, help="repeat the tests for this long (BU-854)")
    parser.add_argument("--hand", choices=sorted(HAND), help="load one program, leave it running, open a console")
    parser.add_argument("--list", action="store_true", help="show the suites and exit")
    args = parser.parse_args(argv)

    if args.list:
        for suite, names in SUITES.items():
            print(f"{suite:5s} {' '.join(names)}")
        print(f"hand  {' '.join(HAND)}")
        return 0
    if args.hand and (args.suite or args.tests or args.hours):
        parser.error("--hand runs alone, without --suite, --tests or --hours")
    if args.hand and args.fixture != HAND[args.hand]:
        parser.error(f"{args.hand} needs --fixture {HAND[args.hand]}: power off before changing it")
    names = [args.hand] if args.hand else args.tests.split(",") if args.tests else SUITES.get(args.suite)
    if not names or not args.port:
        parser.error("give --port and one of --suite, --tests or --hand")
    problem = None if args.hand else fixture_problem(names, args.fixture)
    if problem:
        parser.error(problem)
    if not 0 <= args.hours <= 72:
        parser.error("--hours must be between 0 and 72")
    if args.hours and args.reset not in ("rts", "dtr"):
        parser.error("--hours needs --reset rts or dtr: nobody presses a button all night")
    if args.hours and "irq_sources" in names:
        parser.error("irq_sources needs a person at the button: leave it out of --hours")
    if args.reset == "none" and len(names) > 1:
        parser.error("--reset none can run one test: the next one needs the bootloader back")

    baud = args.baud or round(args.clk_hz / CLOCKS_PER_BIT)
    stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    out = Path(args.log_dir) / f"{args.die}_{stamp}"
    out.mkdir(parents=True, exist_ok=True)
    link = load_fw.open_port(args.port, baud, 0.2)
    print(f"die {args.die}: clk {args.clk_hz / 1e6:g} MHz, {baud} baud on {args.port}; logs in {out}")

    if args.hand:
        with open(out / f"{args.hand}.log", "w") as log:
            bench = Bench(link, args.clk_hz, args.reset, log)
            problem = start(bench, find_image(args, args.hand, out))
            if problem:
                print(problem)
                return 1
            print(f"{args.hand} is running. Type a line to send it; an empty line leaves it running and exits.")
            console(bench)
        return 0

    rows, passes, until = [], 0, time.monotonic() + args.hours * 3600
    # Each row is written as its test ends, so a stopped run keeps what it has.
    with open(out / "summary.csv", "w", newline="") as summary:
        writer = csv.writer(summary)
        writer.writerow(["die", "test", "verdict", "detail", "clk_hz", "baud", "seconds", "note", "pass", "ended"])
        summary.flush()
        while not passes or time.monotonic() < until:
            passes += 1
            for name in names:
                started, stopped = time.monotonic(), False
                path = out / (f"{name}.log" if passes == 1 else f"{name}_pass{passes}.log")
                with open(path, "w") as log:
                    try:
                        verdict, detail = run_one(Bench(link, args.clk_hz, args.reset, log), name,
                                                  find_image(args, name, out), args.timeout)
                    except (KeyboardInterrupt, EOFError):
                        verdict, detail, stopped = "INTERRUPTED", "stopped by the operator", True
                    except Exception as exc:             # one bad test must not lose the rest
                        verdict, detail = "ERROR", (str(exc).strip().splitlines() or [type(exc).__name__])[-1]
                if passes > 1 and verdict == "PASS":
                    path.unlink()                        # this run's own transcript; the row stays
                rows.append([args.die, name, verdict, detail, f"{args.clk_hz:.0f}", baud,
                             f"{time.monotonic() - started:.1f}", args.note, passes,
                             datetime.datetime.now().isoformat(timespec="seconds")])
                writer.writerow(rows[-1])
                summary.flush()
                if passes == 1 or verdict != "PASS":
                    print(f"  {name:18s} {verdict:11s} {detail}", flush=True)
                if stopped:
                    left = names[names.index(name) + 1:]
                    print(f"stopped in pass {passes}; not run: {', '.join(left) or 'none'}")
                    return 130
            if args.hours:
                print(f"pass {passes}: {sum(r[2] != 'PASS' for r in rows)} not passed so far", flush=True)

    bad = [r[1] for r in rows if r[2] != "PASS"]
    print(f"{len(rows) - len(bad)}/{len(rows)} passed" + (f"; not passed: {', '.join(dict.fromkeys(bad))}" if bad else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
