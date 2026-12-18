"""A small functional-coverage collector for the directed cocotb suites.

A Cross is a named set of bins, the product of some axes. A test samples a
tuple per event; at the end, check() fails the test if any bin was never
hit, and report() logs the hit counts. Nothing here is persistent: each test
that owns a cross must reach every bin on its own, so a coverage goal is
just another assertion and CI enforces it like one.

    cross = Cross("DATA store", size=["byte", "half", "word"], occ=range(5),
                  legal=lambda size, occ: ...)
    cross.sample(size="word", occ=3)
    cross.check()
"""

import itertools
import logging

log = logging.getLogger("cocotb.coverage")


class Cross:
    def __init__(self, name, legal=None, **axes):
        self.name = name
        self.axes = list(axes)
        bins = itertools.product(*(list(v) for v in axes.values()))
        self.hits = {b: 0 for b in bins
                     if legal is None or legal(**dict(zip(self.axes, b)))}

    def sample(self, **values):
        key = tuple(values[a] for a in self.axes)
        if key not in self.hits:
            raise AssertionError(f"{self.name}: {values} is not a bin of this cross")
        self.hits[key] += 1

    def holes(self):
        return [dict(zip(self.axes, b)) for b, n in self.hits.items() if n == 0]

    def report(self):
        hit = sum(1 for n in self.hits.values() if n)
        log.info("coverage %s: %d/%d bins", self.name, hit, len(self.hits))
        return hit, len(self.hits)

    def check(self):
        self.report()
        holes = self.holes()
        assert not holes, f"coverage {self.name}: {len(holes)} bins never hit: {holes[:8]}"
