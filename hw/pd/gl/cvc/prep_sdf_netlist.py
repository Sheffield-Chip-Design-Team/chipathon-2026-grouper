#!/usr/bin/env python3
"""Build copies of the netlist and an SDF that OSS CVC annotates completely.

CVC stops reading an SDF at the first pin reference of the form
`<escaped instance>.A[9]` (escaped name containing `\\.` plus a bus bit:
"illegal Verilog name"), and every delay after that line is lost. This renames
`.`, `[` and `]` inside escaped identifiers to `_`, in both files the same way
(as run_chip_core_gl.py does for Icarus), so the names are plain.

  python3 -I prep_sdf_netlist.py NETLIST.v IN.sdf OUT_NETLIST.v OUT.sdf
"""
import re
import sys

nl_in, sdf_in, nl_out, sdf_out = sys.argv[1:5]

text = open(nl_in).read()
text, n = re.subn(r"\\(\S+)(?=\s)", lambda m: "\\" + re.sub(r"[.\[\]]", "_", m[1]), text)
open(nl_out, "w").write(text)

sdf = open(sdf_in).read()
sdf, k = re.subn(r"\\[.\[\]]", "_", sdf)
open(sdf_out, "w").write(sdf)
print(f"{nl_out}: {n} escaped identifiers; {sdf_out}: {k} escaped characters renamed")
