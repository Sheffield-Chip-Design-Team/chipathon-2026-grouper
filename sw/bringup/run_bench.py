#!/usr/bin/env python3
"""Run the sw/tests firmware on a real die and record a verdict for each test.

For every test: build it, put the chip back in the ROM bootloader, load the
image over the UART (every block read back), boot it, play the host's side of
the test, and wait for the firmware's TEST_RESULT line. The transcript of every
test and a summary CSV go to --log-dir.

    sw/bringup/run_bench.py --port /dev/ttyUSB0 --suite core --die D01
    sw/bringup/run_bench.py --port /dev/ttyUSB0 --clk-hz 8000000 --tests fibonnaci,uart_irq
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
    loop    jumpers 4-0, 5-1, 6-2, 3-7, 15-16, pull-ups on those nets
"""

import argparse
import csv
import datetime
import os
import subprocess
import sys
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
    bench.operator("pull gpio_17 high (jumper to VDD), then press Enter")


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
# Not run here: gpio_echo (needs a pattern generator on pads 0-7), gpio_sync
# (the testbench times pad edges against the clock) and qspi_dbg (a scripted
# JTAG session runs alongside the firmware).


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

    def wait_for(self, text, timeout):
        """Read until `text` has appeared since the last match. Returns the line holding it."""
        deadline = time.monotonic() + timeout
        while text not in self.seen:
            if time.monotonic() > deadline:
                raise TimeoutError(f"no {text!r} within {timeout:.0f} s")
            chunk = self.link.read(64)
            if chunk:
                piece = chunk.decode("ascii", errors="replace")
                self.seen += piece
                self.log.write(piece)
                self.log.flush()
        at = self.seen.index(text)
        end = self.seen.find("\n", at)
        line = self.seen[at:end if end >= 0 else len(self.seen)]
        self.seen = self.seen[at + len(text):]
        return line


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


def run_one(bench, name, image, timeout):
    """Load and run one image. Returns (verdict, detail)."""
    words = bootloader.image_words(str(image))
    bootloader.check_image(words, bootloader.RAM_BASE)
    bench.seen = ""
    bench.reset()
    bench.link.timeout = 5.0                           # a 64-word read-back is one read() call
    try:
        load_fw.wait_for_greeting(bench.link, 5.0)
        load_fw.load(bench.link, words, bootloader.RAM_BASE, verify=True, quiet=True, dump=False)
    except SystemExit as exc:                          # load_fw reports through SystemExit
        return "LOAD_FAIL", f"greeting or read-back failed ({exc}); see the console output"
    finally:
        bench.link.timeout = 0.2
    bench.link.reset_input_buffer()
    bench.link.write(bootloader.frame_boot())
    bench.link.flush()

    detail = ""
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
            got = int(bench.wait_for("rom_crc:", timeout).split("rom_crc:")[1].split()[0], 16)
            if got != rom_crc():
                detail = f"ROM CRC {got:08x}, expected {rom_crc():08x}; "
        if name == "qspi_bench":
            detail = bench.wait_for("bench ram:", timeout) + "; " + bench.wait_for("bench psram:", timeout) + "; "
        line = bench.wait_for("TEST_RESULT:", timeout)
    except TimeoutError as exc:
        return "TIMEOUT", detail + str(exc)
    time.sleep(0.2)                                    # let the rest of the line arrive
    bench.link.read(256)
    passed = "PASS" in line and "ROM CRC" not in detail
    return ("PASS" if passed else "FAIL"), detail + line.strip()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0],
                                     formatter_class=argparse.RawDescriptionHelpFormatter,
                                     epilog=__doc__.split("\n\n", 1)[1])
    parser.add_argument("--port", help="serial port, e.g. /dev/ttyUSB0")
    parser.add_argument("--clk-hz", type=float, default=10e6, help="clock on the clk pad (default 10 MHz)")
    parser.add_argument("--baud", type=int, help="host baud; default clk-hz / 520")
    parser.add_argument("--suite", choices=sorted(SUITES), help="run the tests one fixture supports")
    parser.add_argument("--tests", help="comma-separated test names (instead of --suite)")
    parser.add_argument("--reset", choices=("manual", "rts", "dtr", "none"), default="manual")
    parser.add_argument("--die", default="unnamed", help="die or board label for the log")
    parser.add_argument("--note", default="", help="free text for the log: supply, temperature")
    parser.add_argument("--log-dir", default=str(REPO / "build" / "bench"))
    parser.add_argument("--images", help="directory of prebuilt <test>.bin files; skips the build")
    parser.add_argument("--timeout", type=float, default=30.0, help="seconds per wait (default 30)")
    parser.add_argument("--list", action="store_true", help="show the suites and exit")
    args = parser.parse_args(argv)

    if args.list:
        for suite, names in SUITES.items():
            print(f"{suite:5s} {' '.join(names)}")
        return 0
    names = args.tests.split(",") if args.tests else SUITES.get(args.suite)
    if not names or not args.port:
        parser.error("give --port and one of --suite or --tests")
    if args.reset == "none" and len(names) > 1:
        parser.error("--reset none can run one test: the next one needs the bootloader back")

    baud = args.baud or round(args.clk_hz / CLOCKS_PER_BIT)
    stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    out = Path(args.log_dir) / f"{args.die}_{stamp}"
    out.mkdir(parents=True, exist_ok=True)
    link = load_fw.open_port(args.port, baud, 0.2)
    print(f"die {args.die}: clk {args.clk_hz / 1e6:g} MHz, {baud} baud on {args.port}; logs in {out}")

    rows = []
    for name in names:
        started = time.monotonic()
        with open(out / f"{name}.log", "w") as log:
            try:
                image = Path(args.images) / f"{name}.bin" if args.images else build(name, out)
                verdict, detail = run_one(Bench(link, args.clk_hz, args.reset, log), name, image,
                                          args.timeout)
            except (RuntimeError, OSError, bootloader.BootloaderError) as exc:
                verdict, detail = "ERROR", str(exc).strip().splitlines()[-1]
        rows.append([args.die, name, verdict, detail, f"{args.clk_hz:.0f}", baud,
                     f"{time.monotonic() - started:.1f}", args.note])
        print(f"  {name:18s} {verdict:9s} {detail}")

    with open(out / "summary.csv", "w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["die", "test", "verdict", "detail", "clk_hz", "baud", "seconds", "note"])
        writer.writerows(rows)
    bad = [r[1] for r in rows if r[2] != "PASS"]
    print(f"{len(rows) - len(bad)}/{len(rows)} passed" + (f"; not passed: {', '.join(bad)}" if bad else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
