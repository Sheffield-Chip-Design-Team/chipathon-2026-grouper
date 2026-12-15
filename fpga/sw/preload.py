#!/usr/bin/env python3
"""Put a RAM image into an already-built bitstream, without re-running synthesis
or implementation, and optionally program the board.

    python fpga/sw/preload.py fpga/demo/fpga_demo.bin --program

Usually run through fpga/fpga.py bake.

Two methods:
  dcp (default)        open the routed checkpoint, set the eight RAMB18 INIT
                       values directly (fpga_mem.py) and re-run write_bitstream
                       only. About a minute. Needs full Vivado.
  updatemem            Vivado's updatemem with the .mmi that write_mmi.tcl
                       wrote next to the bitstream. Takes seconds, but
                       updatemem 2025.2 rejects the .mmi ("Invalid memory type:
                       RAMB18. Valid type is RAMB32"), so it does not work yet.

The preloaded image does not start on its own: the boot ROM still runs first
and waits for commands. Send it 'B' with fpga/sw/boot_ram.py, or set SW15 up
before reset and the FPGA wrapper sends it.

Vivado's tools are found on PATH, or under --vivado-bin (e.g.
C:/Xilinx/Vivado/2024.2/bin).
"""

import argparse
import glob
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import fpga_mem  # noqa: E402

TOP = "grouper_nexys4ddr_top"


def find_run_dir(start):
    hits = sorted(glob.glob(os.path.join(start, "**", "impl_1", TOP + ".bit"), recursive=True),
                  key=os.path.getmtime)
    if not hits:
        sys.exit(f"no {TOP}.bit under {start}: build first, or pass --run-dir")
    return Path(hits[-1]).parent


def tool(name, vivado_bin):
    for cand in ([str(Path(vivado_bin) / n) for n in (name, name + ".bat")] if vivado_bin else []) \
            + [shutil.which(name), shutil.which(name + ".bat")]:
        if cand and Path(cand).exists():
            return cand
    sys.exit(f"cannot find {name}: put Vivado's bin directory on PATH or pass --vivado-bin")


def run(cmd):
    print("+", " ".join(str(c) for c in cmd))
    subprocess.run([str(c) for c in cmd], check=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("image", help="RAM-linked .bin (e.g. fpga/demo/fpga_demo.bin)")
    ap.add_argument("--run-dir", help="Vivado impl_1 run directory (default: newest under ./build)")
    ap.add_argument("--out", help="output bitstream (default: <image>.bit beside the image)")
    ap.add_argument("--method", choices=["dcp", "updatemem"], default="dcp")
    ap.add_argument("--program", action="store_true", help="program the board afterwards")
    ap.add_argument("--vivado-bin", help="directory holding vivado and updatemem")
    a = ap.parse_args()

    image = fpga_mem.load_image(a.image)
    run_dir = Path(a.run_dir) if a.run_dir else find_run_dir("build")
    bit_in = run_dir / (TOP + ".bit")
    out = Path(a.out) if a.out else Path(a.image).with_suffix(".bit")
    print(f"image {a.image} -> {out}\nbase  {bit_in}")

    with tempfile.TemporaryDirectory() as tmp:
        if a.method == "updatemem":
            mmi = run_dir / "grouper_nexys4ddr.mmi"
            if not mmi.exists():
                sys.exit(f"{mmi} missing: was the bitstream built with fpga/scripts/vivado_hooks.tcl?")
            mem = Path(tmp) / "image.mem"
            fpga_mem.write_mem(image, mem)
            run([tool("updatemem", a.vivado_bin), "-force", "-meminfo", mmi, "-data", mem,
                 "-bit", bit_in, "-proc", "ram", "-out", out])
        else:
            dcp = run_dir / (TOP + "_routed.dcp")
            cells = run_dir / "grouper_nexys4ddr_brams.txt"
            if not dcp.exists() or not cells.exists():
                sys.exit(f"need {dcp} and {cells}")
            lines = [f"open_checkpoint {{{dcp.as_posix()}}}"]
            for row in cells.read_text().split("\n"):
                if not row.strip():
                    continue
                k, cell, _loc = row.split()
                inits = fpga_mem.ramb18_inits(fpga_mem.lane_bytes(image, int(k)))
                lines.append(f"set c [get_cells {{{cell}}}]")
                lines += [f"set_property {n} 256'h{v} $c" for n, v in inits.items()]
            lines.append(f"write_bitstream -force {{{out.resolve().as_posix()}}}")
            script = Path(tmp) / "preload.tcl"
            script.write_text("\n".join(lines) + "\n")
            run([tool("vivado", a.vivado_bin), "-mode", "batch", "-nojournal", "-nolog", "-source", script])

    # updatemem reports some errors and still exits 0, so check the result exists.
    if not out.exists():
        sys.exit(f"{out} was not written: see the errors above")

    if a.program:
        run([tool("vivado", a.vivado_bin), "-mode", "batch", "-nojournal", "-nolog",
             "-source", HERE.parent / "scripts" / "program.tcl", "-tclargs", out.resolve()])


if __name__ == "__main__":
    main()
