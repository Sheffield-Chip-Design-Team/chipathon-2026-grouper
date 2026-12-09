#!/usr/bin/env python3
"""Tie the test-enable (TE) pin of every inferred ICG low in a synthesised netlist.

LibreLane's Yosys step runs `clockgate` without `-tie_lo`, so the icgtp_* cells it
inserts have TE unconnected. A floating TE is X in gate-level sim and an undefined
input in PnR. This adds one tiel cell per ICG (same style hilomap uses) and connects TE.

usage: tie_icg_te.py NETLIST.v   (edited in place; idempotent)
"""
import re, sys

path = sys.argv[1]
src = open(path).read()
pfx = "gf180mcu_fd_sc_mcu7t5v0__"
inst_re = re.compile(
    r"(  " + pfx + r"icgtp_\d+ (\S+)\s+\()(.*?)(\n  \);)", re.S)
add, n = [], 0

def fix(m):
    global n
    head, name, body, tail = m.groups()
    if re.search(r"\.TE\s*\(", body):
        return m.group(0)
    n += 1
    net = f"\\icg_te_lo_{n} "
    add.append((net, name))
    return f"{head}\n    .TE({net}),{body}{tail}"

out = inst_re.sub(fix, src)
if n:
    wires = "".join(f"  wire {w};\n" for w, _ in add)
    ties = "".join(
        f"  {pfx}tiel \\icg_te_tie_{i+1}  (\n    .ZN({w})\n  );\n"
        for i, (w, _) in enumerate(add))
    # insert wires + ties before the final endmodule
    k = out.rindex("endmodule")
    out = out[:k] + wires + ties + out[k:]
    open(path, "w").write(out)
print(f"tie_icg_te: tied TE on {n} ICG(s)")
