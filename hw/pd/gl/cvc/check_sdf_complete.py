#!/usr/bin/env python3
"""Check that an SDF file is whole and covers the netlist, before CVC reads it.

    check_sdf_complete.py NETLIST.v FILE.sdf

CVC stops quietly at the end of a cut-off SDF: it annotates what it read, reports no error
for the missing rest, and the simulation runs with library-default delays on every cell it
did not reach. So the file is checked here:

  - parentheses balance, and the file ends with the close of (DELAYFILE;
  - every cell instance in the netlist that has timing (everything but fill, filltie,
    fillcap, endcap, antenna and tie cells) has a (CELL with that (INSTANCE;
  - the SDF names no instance the netlist does not have.

Exit 0 and one summary line when all three hold, 1 with the reason otherwise.
"""
import re, sys
nl, sdf = sys.argv[1], sys.argv[2]
PHYS = re.compile(r"__(fill_\d+|filltie|fillcap_\d+|endcap|antenna|tiel|tieh)$")
inst = {}
for m in re.finditer(r"^[ \t]*(gf180mcu\w+)[ \t]+(\\\S+|[A-Za-z_][\w$]*)[ \t]*\(", open(nl).read(), re.M):
    inst[m.group(2).lstrip("\\")] = m.group(1)
need = {n for n, c in inst.items() if not PHYS.search(c)}
text = open(sdf).read()
bare = re.sub(r'"[^"\n]*"', '""', text)
depth = 0; low = 0
for ch in bare:
    if ch == "(": depth += 1
    elif ch == ")":
        depth -= 1; low = min(low, depth)
why = []
if depth != 0 or low < 0: why.append(f"parentheses do not balance ({depth} left open)")
if not re.match(r"\s*\(\s*DELAYFILE\b", bare): why.append("does not start with (DELAYFILE")
if not bare.rstrip().endswith(")"): why.append("does not end with a closing parenthesis")
cells = len(re.findall(r"\(\s*CELL\b", bare))
have = {n.replace("\\", "") for n in re.findall(r"\(\s*INSTANCE\s+([^\s)]+)\s*\)", bare)}
missing = need - have; extra = have - set(inst)
if not need: why.append("no cell instances found in the netlist")
if missing: why.append(f"{len(missing)} of {len(need)} timed instances have no CELL entry (e.g. {sorted(missing)[0]})")
if extra: why.append(f"{len(extra)} SDF instances are not in the netlist (e.g. {sorted(extra)[0]})")
if why:
    print("SDF INCOMPLETE: " + "; ".join(why)); sys.exit(1)
print(f"SDF complete: {cells} CELL entries, all {len(need)} timed instances covered, {len(inst) - len(need)} physical-only cells")
