#!/usr/bin/env python3
"""Run a bench suite over a grid of supply voltage and clock, and print the shmoo.

The firmware is built once; every point then runs run_bench.py with those images.
Without instruments the script asks you to set each voltage and clock. With
--psu and --gen (HOST:PORT of a raw SCPI socket, usually port 5025) it sets them:

    sw/bringup/sweep.py --port /dev/ttyUSB0 --die D01 --reset rts \\
        --volts 3.0,3.3,3.6 --mhz 10,11,12,13 --psu 192.168.1.20:5025

The SCPI commands differ between makes: check --psu-set, --psu-read and --gen-set
against the instrument's manual, and try them with no die fitted. Voltages over
3.6 V are refused. Set the generator's output levels and the supply's current
limit by hand first; the script changes only the voltage and the frequency.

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

V_MAX = 3.6            # top of the signed-off range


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


def numbers(text):
    return [float(x) for x in text.split(",")]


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
    parser.add_argument("--psu", help="supply's SCPI socket, HOST:PORT")
    parser.add_argument("--psu-set", default="VOLT {volts:.3f}")
    parser.add_argument("--psu-read", default="MEAS:CURR?", help="query returning amps")
    parser.add_argument("--gen", help="generator's SCPI socket, HOST:PORT")
    parser.add_argument("--gen-set", default="FREQ {hz:.0f}")
    parser.add_argument("--settle", type=float, default=1.0, help="seconds after each change")
    args = parser.parse_args(argv)
    if max(args.volts) > V_MAX:
        parser.error(f"{max(args.volts)} V is over {V_MAX} V")

    names = args.tests.split(",") if args.tests else run_bench.SUITES[args.suite]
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

    grid, rows = {}, []
    for volts in args.volts:
        for mhz in args.mhz:
            if psu:
                psu.send(args.psu_set.format(volts=volts))
            if gen:
                gen.send(args.gen_set.format(hz=mhz * 1e6))
            manual = [t for t, auto in ((f"supply {volts:g} V", psu), (f"clock {mhz:g} MHz", gen)) if not auto]
            if manual:
                input(f"Set {' and '.join(manual)}, then press Enter ")
            time.sleep(args.settle)

            point = out / f"{volts:g}V_{mhz:g}MHz"
            subprocess.run([sys.executable, str(HERE / "run_bench.py"), "--port", args.port,
                            "--clk-hz", str(mhz * 1e6), "--tests", ",".join(names), "--reset", args.reset,
                            "--die", args.die, "--note", args.note, "--images", str(images),
                            "--timeout", str(args.timeout), "--log-dir", str(point)], check=False)
            summary = list(point.glob("*/summary.csv"))
            with open(summary[0]) if summary else open("/dev/null") as handle:
                results = list(csv.DictReader(handle))
            # The last test has ended, so this is the current of the idle loop after it.
            amps = psu.ask(args.psu_read) if psu else ""
            for r in results:
                rows.append([args.die, volts, mhz, r["test"], r["verdict"], r["detail"], amps, args.note])
            bad = [r["test"] for r in results if r["verdict"] != "PASS"]
            grid[volts, mhz] = "pass" if results and not bad else f"F {bad[0]}" if bad else "no run"
            with open(out / "sweep.csv", "w", newline="") as handle:     # kept if a later point stops the script
                writer = csv.writer(handle)
                writer.writerow(["die", "volts", "mhz", "test", "verdict", "detail", "amps_after", "note"])
                writer.writerows(rows)

    width = max(8, *(len(v) for v in grid.values())) + 2
    print("\n" + "V \\ MHz".ljust(9) + "".join(f"{m:g}".ljust(width) for m in args.mhz))
    for volts in sorted(args.volts, reverse=True):
        print(f"{volts:g}".ljust(9) + "".join(grid[volts, m].ljust(width) for m in args.mhz))
    print(f"\n{out / 'sweep.csv'}")
    return 0 if all(v == "pass" for v in grid.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
