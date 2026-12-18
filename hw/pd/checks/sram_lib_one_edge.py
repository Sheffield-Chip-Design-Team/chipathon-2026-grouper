"""Write a copy of the SRAM liberty that charges CLK energy once per cycle.

The OCD sram1024x8m8wm1 liberty puts the datasheet's per-cycle read/write
energy (specs/4_Power_Consumption2.csv: uW at 1 MHz = pJ per cycle) on both
rise_power and fall_power of CLK, and OpenSTA charges both edges, so SRAM
power comes out doubled (EM review, 18 Dec 2026). This zeroes CLK's
fall_power tables and leaves everything else as it is.

    python3 sram_lib_one_edge.py IN.lib OUT.lib
"""
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
t = open(src).read()
m = re.search(r"pin\s*\(\s*CLK\s*\)\s*\{", t)
assert m, "no pin(CLK)"
end = re.search(r"\n\s*(pin|pg_pin|bus)\s*\(", t[m.end():])
a, b = m.start(), m.end() + (end.start() if end else len(t) - m.end())
clk = t[a:b]
n = 0


def zero(mm):
    global n
    n += 1
    vals = mm.group(2)
    z = ", ".join("0" for _ in vals.split(","))
    return mm.group(1) + z + mm.group(3)


clk2 = re.sub(r"(fall_power\s*\([^)]*\)\s*\{\s*index_1\s*\([^)]*\);\s*values\s*\(\s*\")([^\"]*)(\")", zero, clk)
assert n >= 2, f"expected CLK fall_power tables, found {n}"
open(dst, "w").write(t[:a] + clk2 + t[b:])
print(f"{dst}: zeroed {n} CLK fall_power tables")
