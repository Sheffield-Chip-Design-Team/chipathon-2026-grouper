#!/usr/bin/env python3
"""Run a bench suite over a grid of supply voltage and clock, and print the shmoo.

The firmware is built once; every point then runs run_bench.py with those images.

    sw/bringup/sweep.py --port /dev/ttyUSB0 --die D01 --fixture A --reset rts \\
        --volts 3.0,3.15,3.3,3.45 --mhz 8,9,10,11,12,13,14,15,16

This script never sets the supply. You set each voltage by hand, with the
supply's current limit and over-voltage trip already on, and type what a meter
reads at the chip; a reading more than 50 mV from the point is refused. Voltages
outside 3.0-3.45 V are refused: the design was signed off for 3.0-3.6 V, and
the gap at the top is for the supply's own error and overshoot. Clocks outside
1-16 MHz are refused.

--psu HOST:PORT (a raw SCPI socket) reads the supply's voltage and current
before and after every point and stops the sweep if either is out of bounds.
--gen HOST:PORT sets the generator's frequency only, reads it back, and returns
it to 10 MHz at the end, on an error and on Ctrl-C. Set its levels by hand.
SCPI differs between makes: check the --psu-* and --gen-* strings against the
manuals, and try them with no die fitted.

Results: <log-dir>/<die>_sweep_<time>/sweep.csv, one row per test per point, with
the runner's own logs beside it. An F in the grid names the first test to fail.
"""

import argparse
import csv
import datetime
import socket
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import run_bench  # noqa: E402

V_MIN, V_MAX = 3.0, 3.45
F_MIN, F_MAX = 1.0, 16.0        # MHz: what BU-007 checked at the socket
V_TOL = 0.05           # measured against requested
F_TOL = 0.002
F_SAFE = 10e6          # where the generator is left


class Unsafe(Exception):
    """A reading that must stop the sweep, not just fail the point."""


class Scpi:
    def __init__(self, address):
        host, _, port = address.partition(":")
        self.sock = socket.create_connection((host, int(port or 5025)), timeout=5)

    def send(self, text):
        self.sock.sendall(text.encode() + b"\n")

    def ask(self, text):
        self.send(text)
        reply = b""
        while not reply.endswith(b"\n"):
            piece = self.sock.recv(256)
            if not piece:
                raise OSError("instrument closed the connection")
            reply += piece
        return reply.decode().strip()


    def number(self, text):
        reply = self.ask(text)
        try:
            return float(reply.split(",")[0])
        except ValueError:
            raise Unsafe(f"{text} answered {reply!r}, not a number") from None


def set_clock(gen, args, hz):
    """Set the frequency and believe only what the generator reads back."""
    gen.send(args.gen_set.format(hz=hz))
    got = gen.number(args.gen_read)
    if not abs(got - hz) <= F_TOL * hz:      # not <=, so that NaN stops too
        raise Unsafe(f"generator reads {got:.0f} Hz after being set to {hz:.0f} Hz")
    return got


def check_supply(psu, args, volts):
    """Read the supply. Returns (volts, amps); raises Unsafe when out of bounds."""
    v, a = psu.number(args.psu_volts), psu.number(args.psu_amps)
    if not abs(v - volts) <= V_TOL:
        raise Unsafe(f"supply reads {v:.3f} V, expected {volts:g} V")
    if not a <= args.max_ma / 1000:
        raise Unsafe(f"supply current {a * 1000:.1f} mA is over {args.max_ma:g} mA")
    return v, a


def ask_volts(volts):
    """The operator sets the supply and reports the meter at the chip."""
    reply = input(f"Set the supply to {volts:g} V by hand. Volts on the meter at the chip: ")
    try:
        got = float(reply)
    except ValueError:
        raise Unsafe(f"{reply!r} is not a voltage") from None
    if not abs(got - volts) <= V_TOL:
        raise Unsafe(f"the chip has {got:g} V, expected {volts:g} V")
    return got


def numbers(text):
    return [float(x) for x in text.split(",")]


def run_point(args, names, images, point, mhz):
    """Run the tests at one point. Returns (exit code, one result per test)."""
    try:
        code = subprocess.run(
            [sys.executable, str(HERE / "run_bench.py"), "--port", args.port, "--fixture", args.fixture,
             "--clk-hz", str(mhz * 1e6), "--tests", ",".join(names), "--reset", args.reset,
             "--die", args.die, "--note", args.note, "--images", str(images),
             "--timeout", str(args.timeout), "--log-dir", str(point)], check=False).returncode
    except KeyboardInterrupt:
        code = 130
    results = []
    for path in point.glob("*/summary.csv"):
        with open(path) as handle:
            results += list(csv.DictReader(handle))
    # A test with no result gets a row of its own: the point that stopped the run matters most.
    ran = {r["test"] for r in results}
    results += [{"test": n, "verdict": "INCOMPLETE", "detail": f"no result; run_bench exit {code}"}
                for n in names if n not in ran]
    return code, results


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0],
                                     formatter_class=argparse.RawDescriptionHelpFormatter,
                                     epilog=__doc__.split("\n\n", 1)[1])
    parser.add_argument("--port", required=True)
    parser.add_argument("--volts", type=numbers, default=[3.3], help="comma-separated, default 3.3")
    parser.add_argument("--mhz", type=numbers, default=[10.0], help="comma-separated, default 10")
    parser.add_argument("--suite", choices=sorted(run_bench.SUITES), default="core")
    parser.add_argument("--tests", help="comma-separated test names (instead of --suite)")
    parser.add_argument("--reset", choices=("manual", "rts", "dtr"), default="manual")
    parser.add_argument("--die", default="unnamed")
    parser.add_argument("--note", default="", help="free text, for example the temperature")
    parser.add_argument("--timeout", type=float, default=30.0)
    parser.add_argument("--log-dir", default=str(run_bench.REPO / "build" / "bench"))
    parser.add_argument("--images", help="directory of prebuilt <test>.bin files; skips the build")
    parser.add_argument("--fixture", help="the fixture that is on the board now (see run_bench.py)")
    parser.add_argument("--psu", help="supply's SCPI socket, HOST:PORT: read only, never set")
    parser.add_argument("--psu-volts", default="MEAS:VOLT?", help="query returning volts")
    parser.add_argument("--psu-amps", default="MEAS:CURR?", help="query returning amps")
    parser.add_argument("--max-ma", type=float, default=40.0, help="stop above this supply current (default 40): the chip's limit plus "
                             "the board's own current from BU-011")
    parser.add_argument("--gen", help="generator's SCPI socket, HOST:PORT: frequency only")
    parser.add_argument("--gen-set", default="FREQ {hz:.0f}")
    parser.add_argument("--gen-read", default="FREQ?")
    parser.add_argument("--settle", type=float, default=1.0, help="seconds after each change")
    args = parser.parse_args(argv)
    if not all(V_MIN <= v <= V_MAX for v in args.volts):
        parser.error(f"voltages must be within {V_MIN}-{V_MAX} V")
    if not all(F_MIN <= f <= F_MAX for f in args.mhz):       # refuses NaN too
        parser.error(f"clocks must be within {F_MIN:g}-{F_MAX:g} MHz")
    for name, text in (("--psu-volts", args.psu_volts), ("--psu-amps", args.psu_amps)):
        if not text.strip().endswith("?") or ";" in text:
            parser.error(f"{name} must be a single query: this script does not set the supply")

    names = args.tests.split(",") if args.tests else run_bench.SUITES[args.suite]
    problem = run_bench.fixture_problem(names, args.fixture)
    if problem:
        parser.error(problem)
    stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    out = Path(args.log_dir) / f"{args.die}_sweep_{stamp}"
    out.mkdir(parents=True)
    images = Path(args.images) if args.images else out / "images"
    if not args.images:
        images.mkdir()
        for name in names:
            run_bench.build(name, images)
    psu = Scpi(args.psu) if args.psu else None
    gen = Scpi(args.gen) if args.gen else None

    grid, status = {}, "done"
    with open(out / "sweep.csv", "w", newline="") as table:
        writer = csv.writer(table)
        writer.writerow(["die", "volts", "volts_measured", "mhz", "mhz_measured", "test", "verdict", "detail",
                         "amps_after", "note"])
        table.flush()
        try:
            for volts in args.volts:
                at_chip = ask_volts(volts)
                for mhz in args.mhz:
                    clock = set_clock(gen, args, mhz * 1e6) / 1e6 if gen else ""
                    if not gen:
                        input(f"Set the clock to {mhz:g} MHz, then press Enter ")
                    time.sleep(args.settle)
                    if psu:
                        check_supply(psu, args, volts)
                    code, results = run_point(args, names, images, out / f"{volts:g}V_{mhz:g}MHz", mhz)
                    amps, unsafe = "", None
                    if psu:
                        try:
                            amps = check_supply(psu, args, volts)[1]
                        except (Unsafe, OSError) as exc:
                            unsafe, amps = exc, str(exc)
                    for r in results:                    # written before anything stops the sweep
                        writer.writerow([args.die, volts, at_chip, mhz, clock, r["test"], r["verdict"],
                                         r["detail"], amps, args.note])
                    table.flush()
                    bad = [r for r in results if r["verdict"] != "PASS"]
                    grid[volts, mhz] = "pass"
                    if bad:
                        mark = "F" if bad[0]["verdict"] == "FAIL" else bad[0]["verdict"]
                        grid[volts, mhz] = f"{mark} {bad[0]['test']}"
                    if unsafe:
                        raise unsafe
                    if code == 130:
                        raise KeyboardInterrupt
        except (KeyboardInterrupt, EOFError):
            status = "stopped by the operator"
        except (Unsafe, OSError) as exc:
            status = f"STOPPED: {exc}. Switch the supply off now and find out why"
        finally:
            if gen:
                try:
                    set_clock(gen, args, F_SAFE)
                    print(f"\ngenerator back at {F_SAFE / 1e6:g} MHz")
                except (Unsafe, OSError) as exc:
                    print(f"\nGENERATOR NOT RESTORED ({exc}): set {F_SAFE / 1e6:g} MHz by hand")
            print("The supply is still where you left it: set it back to 3.3 V, or switch it off.")
    print(status)

    width = max([8] + [len(v) for v in grid.values()]) + 2
    print("\n" + "V \\ MHz".ljust(9) + "".join(f"{m:g}".ljust(width) for m in args.mhz))
    for volts in sorted(args.volts, reverse=True):
        print(f"{volts:g}".ljust(9) + "".join(grid.get((volts, m), "not run").ljust(width) for m in args.mhz))
    print(f"\n{out / 'sweep.csv'}")
    if status != "done":
        return 130 if status.startswith("stopped") else 2
    return 0 if all(v == "pass" for v in grid.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
