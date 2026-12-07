#!/usr/bin/env python3
"""Build and run the macro-level GLS with Icarus + cocotb.

    PDK_ROOT=/foss/pdks python3 hw/tb/top/run_chip_core_gl.py \\
        --netlist <run>/final/nl/grouper_soc_chip_core.nl.v [--sdf <corner>.sdf]

Must be run from the repo root (the cocotb module is hw.tb.top.test_chip_core_gl).
Runs the tests once per --flop-init value and exits non-zero if any test fails.

Default is zero delay and functional. --sdf switches to a delay simulation: cell
delays from the SDF (wire delays are dropped, Icarus cannot annotate them), and the vendor SRAM model. Icarus does NOT perform
$setup/$hold checks, so a delay sim only shows a timing problem as wrong
behaviour. STA remains the timing signoff.
"""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

from cocotb_tools.runner import get_results, get_runner

REPO = Path(__file__).resolve().parents[3]
TOP = "grouper_soc_chip_core"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--netlist", required=True, type=Path)
    ap.add_argument("--build-dir", type=Path, default=REPO / "build" / "gl")
    ap.add_argument("--testcase", default=None, help="run a single test")
    ap.add_argument("--waves", action="store_true")
    ap.add_argument("--flop-init", default="0,1,random",
                    help="comma list of 0, 1, random: power-up value of the flops")
    ap.add_argument("--seed", type=int, default=1, help="seed for --flop-init random")
    ap.add_argument("--sdf", type=Path, default=None, help="annotate delays from this SDF")
    args = ap.parse_args()

    if not args.netlist.is_file():
        sys.exit(f"netlist not found: {args.netlist}")
    build = args.build_dir.resolve()
    build.mkdir(parents=True, exist_ok=True)

    subprocess.run([str(REPO / "hw/pd/gl/prep_cells.sh"), str(build)], check=True)

    gl = REPO / "hw/pd/gl"
    sram = gl / ("gf180mcu_ocd_ip_sram_1024x8m8wm1_gl_model.v" if args.sdf
                 else "sram1024x8_zero_delay_model.v")
    sources = [
        build / "gf180mcu_cells.v",
        gl / "gf180mcu_rst_buf_gl_model.v",
        sram,
        args.netlist.resolve(),
    ]
    build_args = ["-g2012", "-Wno-timescale"]
    if args.sdf:
        # Icarus rejects the vendor model's per-bit CLK => Q[n] arcs; use one
        # CLK *> Q arc in a build copy.
        text = sram.read_text()
        text, n = re.subn(r"\(posedge CLK => \(Q\[0\]\s*: 1'bx\)\)", "(CLK *> Q)", text)
        text, m = re.subn(r"^.*\(posedge CLK => \(Q\[[1-7]\].*\n", "", text, flags=re.M)
        assert (n, m) == (1, 7), "SRAM model output arcs not found"
        sources[2] = build / "sram_sdf.v"
        sources[2].write_text(text)
        if not args.sdf.is_file():
            sys.exit(f"SDF not found: {args.sdf}")
        # Icarus aborts annotating INTERCONNECT (wire) delays on this netlist, so
        # drop them: the delay sim has cell delays only.
        sdf = build / "cells_only.sdf"
        with args.sdf.open() as src, sdf.open("w") as out:
            out.writelines(l for l in src if not l.lstrip().startswith("(INTERCONNECT "))
        top = build / "gl_sdf.v"
        top.write_text(f'module gl_sdf; initial $sdf_annotate("{sdf}", {TOP}); endmodule\n')
        sources.append(top)
        build_args += ["-gspecify", "-s", "gl_sdf"]
        defines = {}
    else:
        build_args += ["-gno-specify"]
        defines = {"FUNCTIONAL": None, "UNIT_DELAY": "#0"}

    runner = get_runner("icarus")
    runner.build(
        sources=sources,
        hdl_toplevel=TOP,
        build_dir=build / "sim_build",
        defines=defines,
        build_args=build_args,
        timescale=("1ns", "1ps"),
        always=True,
    )
    os.environ.setdefault("PYTHONPATH", str(REPO))

    summary, bad = [], False
    for init in args.flop_init.split(","):
        results = runner.test(
            hdl_toplevel=TOP,
            test_module="hw.tb.top.test_chip_core_gl",
            testcase=args.testcase,
            build_dir=build / "sim_build",
            test_dir=build,
            results_xml=str(build / f"results_{init}.xml"),
            plusargs=[f"+flop_init={init}", f"+flop_seed={args.seed}"],
            waves=args.waves,
        )
        total, failed = get_results(results)
        bad |= failed != 0 or total == 0
        summary.append(f"flop_init={init}: {total - failed}/{total} passed")
    print("\n".join(["===== GLS summary ====="] + summary), flush=True)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
