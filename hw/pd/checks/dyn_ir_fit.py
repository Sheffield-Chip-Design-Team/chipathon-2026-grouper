"""Supply-voltage models for dyn_ir_hold.py, from the ff_n40C libraries at 1.98, 3.60 and 5.50 V.

    dyn_ir_fit.py OUT.json [--libdir DIR]

delay  per cell type, (Vt, a) of delay ~ V / (V - Vt)^a, fitted exactly through the three
       libraries (mean of every arc's cell_rise/cell_fall at slew 0.15 ns, load 0.015 pF).
hold   per sequential cell and constrained pin, every hold_rising / removal_rising table
       (rise and fall constraint, indexed by constrained-pin slew then CLK slew, in ns) at
       the three voltages, so the checker can read the hold time at a path's own slews and
       at a reduced supply.
       The SRAM macro is characterised at ff_n40C 1.98 V and 3.60 V only: its hold_rising
       tables are stored for those two voltages (transposed to the same index order), and
       the checker interpolates linearly between them.
"""
import argparse, glob, json, os, re
import numpy as np
from scipy.optimize import brentq

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--libdir", default=None,
                help="default: gf180mcu_fd_sc_mcu7t5v0/lib of the sign-off PDK (pdkroot.py)")
ap.add_argument("--macro-libdir", default=None,
                help="directory holding the macro's *__ff_n40C_1v98.lib and *__ff_n40C_3v60.lib; "
                     "default: the OCD SRAM 1024x8 cell under ip/")
a = ap.parse_args()
if a.macro_libdir is None:
    a.macro_libdir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../ip/gf180mcu_ocd_ip_sram/cells",
                                  "gf180mcu_ocd_ip_sram__sram1024x8m8wm1")
if a.libdir is None:
    from pdkroot import pdk_root
    a.libdir = f"{pdk_root()}/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib"
VS = ("1v98", "3v60", "5v50")
V = np.array([1.98, 3.60, 5.50])


def blocks(text, start_re):
    """(name, body) for each top-level group matching start_re, by brace counting."""
    for m in re.finditer(start_re, text):
        i = text.index("{", m.end() - 1); depth = 0
        for j in range(i, len(text)):
            depth += {"{": 1, "}": -1}.get(text[j], 0)
            if depth == 0:
                yield m.group(1), text[i + 1:j]; break


def table(body):
    i1 = re.search(r'index_1\s*\(\s*"([^"]+)"', body); i2 = re.search(r'index_2\s*\(\s*"([^"]+)"', body)
    rows = re.findall(r'"([^"]+)"', body.split("values", 1)[-1])
    if not (i1 and i2 and rows): return None
    x1 = [float(q) for q in i1.group(1).split(",")]; x2 = [float(q) for q in i2.group(1).split(",")]
    tb = [[float(q) for q in r.split(",")] for r in rows]
    return (x1, x2, tb) if len(tb) == len(x1) and all(len(r) == len(x2) for r in tb) else None


delay = {v: {} for v in VS}; hold = {}
for v in VS:
    text = open(f"{a.libdir}/gf180mcu_fd_sc_mcu7t5v0__ff_n40C_{v}.lib").read()
    for cell, body in blocks(text, r'\n  cell\s*\(\s*"?(\w+)"?\s*\)\s*\{'):
        vals = []
        for m in re.finditer(r'cell_(?:rise|fall)\s*\(\s*\w+\s*\)\s*\{(.*?)\}', body, re.S):
            t = table(m.group(1))
            if not t: continue
            x1, x2, tb = map(np.array, t)
            col = np.array([np.interp(0.015, x2, tb[k]) for k in range(len(x1))])
            vals.append(float(np.interp(0.15, x1, col)))
        if vals: delay[v][cell] = float(np.mean(vals))
        for pin, pbody in blocks(body, r'\n    pin\s*\(\s*"?(\w+)"?\s*\)\s*\{'):
            n = 0   # arcs in library order, the same in every library
            for _, tbody in blocks(pbody, r'\n      (timing)\s*\(\s*\)\s*\{'):
                tt = re.search(r'timing_type\s*:\s*(\w+)', tbody)
                if not tt or tt.group(1) not in ("hold_rising", "removal_rising"): continue
                for edge in ("rise", "fall"):
                    m = re.search(edge + r'_constraint\s*\(\s*\w+\s*\)\s*\{(.*?)\}', tbody, re.S)
                    t = m and table(m.group(1))
                    if t:
                        hold.setdefault(cell, {}).setdefault(pin, {}).setdefault(
                            f"{tt.group(1)}:{edge}:{n}", {})[v] = t
                n += 1

fit = {}
for c in delay["3v60"]:
    if c not in delay["1v98"] or c not in delay["5v50"]: continue
    d = np.array([delay[v][c] for v in VS])
    def g(vt):
        al = np.log((V[0] / V[1]) / (d[0] / d[1])) / np.log((V[0] - vt) / (V[1] - vt))
        return (V[2] / V[1]) * ((V[1] - vt) / (V[2] - vt)) ** al - d[2] / d[1], al
    try:
        vt = brentq(lambda x: g(x)[0], 0.05, 1.9); fit[c] = (vt, g(vt)[1])
    except Exception:
        pass
# keep only constraint tables present at all three voltages
hold = {c: {p: {k: t for k, t in arcs.items() if len(t) == 3} for p, arcs in pins.items()}
        for c, pins in hold.items()}
# Macro (SRAM): hold_rising tables at the two characterised ff_n40C voltages. Its template is
# (related-pin slew, constrained-pin slew): transpose to the standard cells' order.
nmacro = 0
for v in ("1v98", "3v60"):
    libs = glob.glob(f"{a.macro_libdir}/*__ff_n40C_{v}.lib")
    if len(libs) != 1: raise SystemExit(f"ERROR: expected one *__ff_n40C_{v}.lib in {a.macro_libdir}, found {len(libs)}")
    text = open(libs[0]).read()
    for cell, body in blocks(text, r'\n\s*cell\s*\(\s*"?(\w+)"?\s*\)\s*\{'):
        for pin, pbody in blocks(body, r'\n\s*(?:pin|bus)\s*\(\s*"?(\w+)"?\s*\)\s*\{'):
            n = 0
            for _, tbody in blocks(pbody, r'\n\s*(timing)\s*\(\s*\)\s*\{'):
                tt = re.search(r'timing_type\s*:\s*(\w+)', tbody)
                if not tt or tt.group(1) != "hold_rising": continue
                for edge in ("rise", "fall"):
                    m = re.search(edge + r'_constraint\s*\(\s*\w+\s*\)\s*\{(.*?)\}', tbody, re.S)
                    t = m and table(m.group(1).replace("\\\n", " "))
                    if t:
                        x1, x2, tb = t
                        hold.setdefault(cell, {}).setdefault(pin, {}).setdefault(
                            f"hold_rising:{edge}:{n}", {})[v] = (x2, x1, [list(r) for r in zip(*tb)])
                        nmacro += 1
                n += 1
for c, pins in hold.items():
    for p, arcs in pins.items():
        for k, t in arcs.items():
            if set(t) not in ({"1v98", "3v60", "5v50"}, {"1v98", "3v60"}):
                raise SystemExit(f"ERROR: {c}/{p} {k} has tables at {sorted(t)} only")
if not nmacro: raise SystemExit("ERROR: no macro hold tables found")
json.dump({"delay": fit, "hold": hold}, open(a.out, "w"))
print(f"{len(fit)} cells with a delay fit; {len(hold)} cells with hold/removal tables ({nmacro} macro tables at 1.98 / 3.60 V)")
