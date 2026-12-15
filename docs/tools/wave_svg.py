#!/usr/bin/env python3
"""Timing diagrams for the docs, as self-contained SVG.

Two sources, one renderer:

* Simulation windows. `hw/tb/top/wave_window.py` (set WAVE_WINDOW=1) logs a
  cycle window around each trigger as a `WAVE_WINDOW_JSON {...}` line.
  `extract` copies one into docs/assets/waves/src/ so the diagram can be
  rebuilt without the job log:

      wave_svg.py extract /srv/eda/logs/james/job-10387.o sw_reset_inflight 1 \
          docs/assets/waves/src/bank_switch_after.window.json

* Hand-written cycle tables, for protocol illustrations.

Each docs/assets/waves/src/<name>.wave.json describes one diagram and `build`
renders all of them to docs/assets/waves/<name>.svg:

    {
      "title": "...",                       # accessible name
      "window": "bank_switch_after.window.json",   # or inline:
      "signals": {"HREADY": "1101", "HADDR": [16, 16, null, 20]},
      "trigger": 0,                         # cycle numbered 0 (window: its trigger)
      "start": -2, "stop": 10,              # cycles shown, relative to trigger
      "unit": "cycle",                      # header label (e.g. "bit")
      "rows": [["label", "signal", "bit" | "bus" | "bus8" | "addr" | {"0": "IDLE", ...}]],
      "marks": [[3, "bank-switch store"]],  # vertical line before cycle 3
      "shade": [[5, 9, "CPU in reset"]]     # cycles [5, 9)
    }

Bit signals may be written as a string of 0/1/x. In a bus list, null is
"unknown" and "=" repeats the previous value.

    wave_svg.py build          # render every spec
    wave_svg.py build --check  # exit 1 if an SVG is missing or stale
"""
import html
import json
import re
import sys
from pathlib import Path

DOCS = Path(__file__).resolve().parent.parent
SRC = DOCS / "assets/waves/src"
OUT = DOCS / "assets/waves"

CW = 34          # px per cycle
RH = 26          # row height
LW = 168         # label column
PAD = 10

STYLE = """
svg.wave { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 12px; }
.bg { fill: #ffffff; }
.grid { stroke: #e3e6ea; stroke-width: 1; }
.cyc, .lab { fill: #3d4651; }
.cyc { font-size: 10px; }
.bit { fill: none; stroke: #1f5fa8; stroke-width: 1.6; }
.bus { fill: #eef4fb; stroke: #1f5fa8; stroke-width: 1.2; }
.bus0 { fill: #f7f8fa; stroke: #8a96a3; stroke-width: 1.2; }
.busx, .xx { fill: #f1d9d9; stroke: #b04848; stroke-width: 1; }
.bv { fill: #14233a; font-size: 11px; }
.mark { stroke: #c0392b; stroke-width: 1.4; stroke-dasharray: 4 3; }
.mark-t { fill: #c0392b; font-size: 11px; }
.shade { fill: #fff1c9; }
.shade-t { fill: #8a6d1a; font-size: 11px; }
.na { fill: #8a96a3; font-style: italic; }
@media (prefers-color-scheme: dark) {
  .bg { fill: #16191d; }
  .grid { stroke: #2b3138; }
  .cyc, .lab { fill: #c4ccd5; }
  .bit { stroke: #6fa8e8; }
  .bus { fill: #1b2a3c; stroke: #6fa8e8; }
  .bus0 { fill: #1d2126; stroke: #6c7783; }
  .busx, .xx { fill: #3d2222; stroke: #d36b6b; }
  .bv { fill: #e3eaf2; }
  .mark { stroke: #ef7b6c; } .mark-t { fill: #ef7b6c; }
  .shade { fill: #3a3218; } .shade-t { fill: #e0c46c; }
}
"""


def extract(log_path, leg, index):
    """The index-th WAVE_WINDOW_JSON window logged under leg in a job log."""
    cur, found = None, []
    for line in open(log_path, errors="replace"):
        m = re.match(r"===== leg (\S+)", line)
        if m:
            cur = m.group(1)
        elif "WAVE_WINDOW_JSON " in line and cur == leg:
            found.append(json.loads(line.split("WAVE_WINDOW_JSON ", 1)[1]))
    return found[index]


def expand(vals):
    if isinstance(vals, str):
        return [None if c in "xX" else int(c) for c in vals if c in "01xX"]
    out = []
    for v in vals:
        if v == "=":
            v = out[-1]
        elif isinstance(v, str):
            v = int(v, 16)
        out.append(v)
    return out


def fmt(v, kind):
    if v is None:
        return "x"
    if isinstance(kind, dict):
        return kind.get(str(v), str(v))
    if kind == "bus8":
        return f"{v:02X}"
    if kind == "addr":
        return f"{v:08x}"[:4] + "_" + f"{v:08x}"[4:]
    return f"{v:X}"


def render(spec):
    if "window" in spec:
        win = json.loads((SRC / spec["window"]).read_text())
        sig, trig = win["signals"], win["trigger_index"]
    else:
        sig = {k: expand(v) for k, v in spec["signals"].items()}
        trig = spec.get("trigger", 0)
    start, stop = trig + spec["start"], trig + spec["stop"]
    rows = spec["rows"]
    n = stop - start
    width = LW + n * CW + PAD
    texts = [t for _c, t in spec.get("marks", [])] + [t for _a, b, t in spec.get("shade", []) for _ in [0]]
    width = max([width] + [int(PAD + 30 + 7.3 * len(t)) for t in texts])
    body = (len(rows) + 1) * RH + PAD + (14 if spec.get("shade") else 0)
    legend = spec.get("marks", [])
    height = body + 16 * len(legend) + (6 if legend else 0)
    title = html.escape(spec.get("title", ""))
    out = [f'<svg viewBox="0 0 {width} {height}" width="{width}" height="{height}" role="img" '
           f'aria-label="{title}" xmlns="http://www.w3.org/2000/svg" class="wave">',
           f"<title>{title}</title>", f"<style>{STYLE}</style>",
           f'<rect class="bg" x="0" y="0" width="{width}" height="{height}"/>']

    def x_of(c):
        return LW + (trig + c - start) * CW

    for a, b, text in spec.get("shade", []):
        out.append(f'<rect class="shade" x="{x_of(a)}" y="{RH - 4}" width="{x_of(b) - x_of(a)}" height="{body - RH + 4}"/>')
        out.append(f'<text class="shade-t" x="{x_of(a) + 4}" y="{body - 4}">{html.escape(text)}</text>')
    for i in range(n + 1):
        x = LW + i * CW
        out.append(f'<line class="grid" x1="{x}" y1="{RH - 6}" x2="{x}" y2="{body}"/>')
    for i in range(n):
        out.append(f'<text class="cyc" x="{LW + i * CW + CW / 2}" y="{RH - 10}" text-anchor="middle">{start + i - trig}</text>')
    out.append(f'<text class="cyc" x="{LW - 8}" y="{RH - 10}" text-anchor="end">{html.escape(spec.get('unit', 'cycle'))}</text>')

    for r, (label, name, kind) in enumerate(rows):
        y0 = (r + 1) * RH + 4
        hi, lo, mid = y0 + 3, y0 + RH - 9, y0 + (RH - 6) / 2
        out.append(f'<text class="lab" x="{LW - 8}" y="{mid + 4}" text-anchor="end">{html.escape(label)}</text>')
        vals = sig.get(name)
        if vals is None:
            out.append(f'<text class="na" x="{LW + 6}" y="{mid + 4}">not in this build</text>')
            continue
        vals = list(vals[start:stop])
        if kind == "bit":
            pts = []
            for i, v in enumerate(vals):
                x0, x1 = LW + i * CW, LW + (i + 1) * CW
                if v is None:
                    if pts:
                        out.append('<polyline class="bit" points="' + " ".join(f"{a},{b}" for a, b in pts) + '"/>')
                        pts = []
                    out.append(f'<rect class="xx" x="{x0}" y="{hi}" width="{CW}" height="{lo - hi}"/>')
                    continue
                y = hi if v else lo
                pts += [(x0, y), (x1, y)]
            if pts:
                out.append('<polyline class="bit" points="' + " ".join(f"{a},{b}" for a, b in pts) + '"/>')
        else:
            i = 0
            while i < len(vals):
                j = i
                while j + 1 < len(vals) and vals[j + 1] == vals[i]:
                    j += 1
                x0, x1, v, e = LW + i * CW, LW + (j + 1) * CW, vals[i], 4
                poly = f"{x0},{mid} {x0 + e},{hi} {x1 - e},{hi} {x1},{mid} {x1 - e},{lo} {x0 + e},{lo}"
                cls = "busx" if v is None else ("bus0" if v == 0 and kind in ("bus", "bus8") else "bus")
                out.append(f'<polygon class="{cls}" points="{poly}"/>')
                text = fmt(v, kind)
                if (x1 - x0) >= 7 * len(text) + 8:
                    out.append(f'<text class="bv" x="{(x0 + x1) / 2}" y="{mid + 4}" text-anchor="middle">{html.escape(text)}</text>')
                i = j + 1

    # Marks: a numbered dashed line, explained in a legend under the rows.
    for k, (c, text) in enumerate(legend):
        x = x_of(c)
        out.append(f'<line class="mark" x1="{x}" y1="{RH - 4}" x2="{x}" y2="{body}"/>')
        out.append(f'<text class="mark-t" x="{x + 3}" y="{RH + 6}">{k + 1}</text>')
        out.append(f'<text class="mark-t" x="{PAD}" y="{body + 14 + 16 * k}">{k + 1}  {html.escape(text)}</text>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


def build(check=False):
    stale = []
    for spec_path in sorted(SRC.glob("*.wave.json")):
        svg = render(json.loads(spec_path.read_text()))
        dest = OUT / (spec_path.name[: -len(".wave.json")] + ".svg")
        if not dest.exists() or dest.read_text() != svg:
            stale.append(dest)
            if not check:
                dest.write_text(svg)
    for s in stale:
        print(("stale: " if check else "wrote ") + str(s.relative_to(DOCS)))
    return 1 if (check and stale) else 0


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["extract"]:
        log, leg, idx, dest = args[1:5]
        Path(dest).write_text(json.dumps(extract(log, leg, int(idx)), separators=(",", ":")) + "\n")
    elif args[:1] == ["build"]:
        sys.exit(build("--check" in args))
    else:
        print(__doc__)
        sys.exit(2)
