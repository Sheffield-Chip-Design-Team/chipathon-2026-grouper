#!/usr/bin/env python3
"""Turn `check_antennas -verbose` output into ECO targets.

Writes one "net<TAB>inst/pin" line per gate pin with at least one VIOLATED
ratio, de-duplicated (a pin can violate on more than one layer). Prints a
summary to stderr. Exit 0 with no targets is "clean".
"""

import sys


def violations(lines):
    net = pin = layer = None
    for line in lines:
        s = line.strip()
        if s.startswith("Net:"):
            net, pin = s.split()[1], None
        elif s.startswith("Pin:"):
            pin = s.split()[1]
        elif s.startswith("Layer:"):
            layer = s.split()[1]
        elif "VIOLATED" in s and net and pin:
            yield net, pin, layer


def main():
    src = open(sys.argv[1]) if len(sys.argv) > 1 else sys.stdin
    seen = {}
    for net, pin, layer in violations(src):
        seen.setdefault((net, pin), set()).add(layer)
    for (net, pin) in seen:
        print(f"{net}\t{pin}")
    nets = {n for n, _ in seen}
    print(f"{len(seen)} violating pins on {len(nets)} nets", file=sys.stderr)


if __name__ == "__main__":
    main()
