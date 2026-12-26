"""Study: EM at the west supply entry with Metal5 stripes over the Metal4 ring (2-D ladder model).

A candidate fix for the supply-entry finding, not a layout change: nothing here is in the GDS.

The ring (Metal4, 5 um) and a Metal5 stripe laid on it (5 um) are two parallel
conductors along y, tied together by via4 arrays wherever the stripe exists.
Fingers (A12_ACE.def) inject current into Metal4 over their y span; same-net
Metal5 straps/ring sides are ideal sinks: Metal4 there is tied through its via4
junction, and a stripe that merges into the strap joins it directly.
Prints the worst Metal4, Metal5 and via4 current against the techlef DC limits.
Usage: python3 em_entry_fix.py [--before]   (--before: no stripes, as built)
"""
import os
import re
import sys

import numpy as np

DY = 0.1                                   # um per segment
R4, R5 = 0.090 / 5.0, 0.060 / 5.0          # ohm per um of 5 um Metal4 / Metal5
G_VIA = 8 / 0.62 / 4.5                     # S per um of stripe: 8 cuts per 0.62 um row, 4.5 ohm each
LIM4, LIM5 = 0.67 * 5.0, 1.5 * 5.0         # mA, techlef DCCURRENTDENSITY x width
LIM_CUT = 0.18                             # mA per via4 cut
SINKS = {"VDD": [(8.68, 13.68), (29.18, 34.58), (209.18, 214.58)],   # same-net Metal5 over the ring
         "VSS": [(1.68, 6.68), (119.18, 124.58)]}
STRIPES = {"VDD": [(13.68, 29.18), (29.18, 118.18), (125.58, 214.58)],
           "VSS": [(14.68, 28.18), (35.58, 124.58)]}
YMAX = 240.0

t = open(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                      "../integration/A12/project_defs/ACE/A12_ACE.def")).read()


def fingers(net):
    blk = re.search(r"- %s \+ NET.*?\+ FIXED" % net, t, re.S).group(0)
    return sorted((int(a) / 200, int(b) / 200) for _, a, _, b in
                  re.findall(r"LAYER Metal2 \( (\d+) (\d+) \) \( (\d+) (\d+) \)", blk))


def solve(net, itot, stripes):
    n = int(YMAX / DY)
    y = (np.arange(n) + 0.5) * DY
    in5 = np.zeros(n, bool)
    for a, b in stripes:
        in5 |= (y >= a) & (y <= b)
    sink = np.zeros(n, bool)
    for a, b in SINKS[net]:
        sink |= (y >= a) & (y <= b)
    # unknowns: v4[0..n), v5[0..n) (v5 only meaningful where in5)
    N = 2 * n
    G = np.zeros((N, N)); I = np.zeros(N)

    def link(i, j, g):
        G[i, i] += g; G[j, j] += g; G[i, j] -= g; G[j, i] -= g

    for k in range(n - 1):
        link(k, k + 1, 1 / (R4 * DY))
        if in5[k] and in5[k + 1]:
            link(n + k, n + k + 1, 1 / (R5 * DY))
    for k in range(n):
        if in5[k]:
            link(k, n + k, G_VIA * DY)
    ground = [k for k in range(n) if sink[k]] + [n + k for k in range(n) if sink[k] and in5[k]]
    for k in range(n):
        if not in5[k]:
            ground.append(n + k)                # unused Metal5 node
    for a, b in fingers(net):
        ks = [k for k in range(n) if a <= y[k] <= b]
        for k in ks:
            I[k] += itot / 6 / len(ks)
    keep = [i for i in range(N) if i not in set(ground)]
    v = np.zeros(N)
    v[keep] = np.linalg.solve(G[np.ix_(keep, keep)], I[keep])
    i4 = np.abs(np.diff(v[:n])) / (R4 * DY)
    i5 = np.array([abs(v[n + k] - v[n + k + 1]) / (R5 * DY) if in5[k] and in5[k + 1] else 0
                   for k in range(n - 1)])
    # per-cut current: segment current / cuts in the segment
    cuts = G_VIA * DY * 4.5
    via = np.array([abs(v[k] - v[n + k]) * G_VIA * DY / cuts if in5[k] else 0 for k in range(n)])
    k4 = int(np.argmax(i4))
    return i4.max(), y[k4], i5.max(), via.max()


before = "--before" in sys.argv
print("as built (no stripes)" if before else "with Metal5 stripes " + str(STRIPES))
# Chip current in mA: arguments "I:label" after any flags, else the 16 Dec 2026 figures
cases = [(float(x.split(":", 1)[0]), x.split(":", 1)[1] if ":" in x else "")
         for x in sys.argv[1:] if not x.startswith("--")] or \
        [(7.5, "tt, default activity"), (8.0, "ff 3.6 V, default activity"),
         (17.9, "ff 3.6 V, every net 0.5/cycle"), (30.0, "PDNSim's 108 mW case")]
for itot, what in cases:
    row = []
    for net in ("VDD", "VSS"):
        m4, at, m5, cut = solve(net, itot, [] if before else STRIPES[net])
        row.append(f"{net} M4 {m4:5.2f} mA ({m4 / LIM4:4.2f}x @y{at:6.1f})  M5 {m5:5.2f} ({m5 / LIM5:4.2f}x)  cut {cut:5.3f} ({cut / LIM_CUT:4.2f}x)")
    print(f"I = {itot:4.1f} mA [{what:28s}]\n   " + "\n   ".join(row))
print(f"limits: Metal4 {LIM4} mA, Metal5 {LIM5} mA (5 um), via4 {LIM_CUT} mA per cut")
