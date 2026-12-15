#!/usr/bin/env python3
"""Placeholder ACE DEF with JTAG and gpio_16..19 on spare north-edge slots.

NOT submittable: replace it with the organisers' DEF for the 30-pad ring. Every
new pad copies the pin shapes of gpio_15 (slot N06), moved by whole 100 um pad
pitches. N07-N10 are gpio_16..19, N11-N14 are TCK, TMS, TDI, TDO; N15 and N16
stay spare.
"""
import pathlib
import re

PITCH = 20000  # DEF units: 100 um
here = pathlib.Path(__file__).parent / "project_defs/ACE"
text = (here / "A12_ACE.def").read_text()
section = text[text.index("\nPINS "):text.index("END PINS")]
pins = {p.split()[1]: p.rstrip() for p in re.split(r"\n(?=- )", section) if p.startswith("- ")}


def clone(src, dst, slots):
    def move(m):
        x0, y0, x1, y1 = map(int, m.groups())
        dx = slots * PITCH
        return f"( {x0 + dx} {y0} ) ( {x1 + dx} {y1} )"

    body = pins[src].replace(src, dst)
    return re.sub(r"\( (\d+) (\d+) \) \( (\d+) (\d+) \)", move, body)


bidir = [n[len("gpio_15_"):] for n in pins if n.startswith("gpio_15_")]
new = []
for k, gpio in enumerate(range(16, 20), start=1):
    new += [clone(f"gpio_15_{s}", f"gpio_{gpio}_{s}", k) for s in bidir]
for k, name in enumerate(["jtag_tck", "jtag_tms", "jtag_tdi"], start=5):
    new.append(clone("gpio_15_IN", name, k))
    new += [clone(f"gpio_15_{s}", f"{name}_{s}", k) for s in ("PU", "PD")]
new += [clone(f"gpio_15_{s}", f"jtag_tdo_{s}", 8) for s in bidir]

count = int(re.search(r"\nPINS (\d+)", text).group(1))
text = re.sub(r"\nPINS \d+", f"\nPINS {count + len(new)}", text)
text = text.replace("END PINS", "\n".join(new) + "\nEND PINS")
(here / "A12_ACE_hz_placeholder.def").write_text(text)
print(f"added {len(new)} pins")
