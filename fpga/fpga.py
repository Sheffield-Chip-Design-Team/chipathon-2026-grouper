#!/usr/bin/env python3
"""GrouperSoC on the Nexys 4 DDR: build, program and load from Python.

No bash, no make. Works on Windows and Linux. See fpga/README.md.

  python fpga/fpga.py ports                          list serial ports
  python fpga/fpga.py program                        program the empty-RAM bitstream
  python fpga/fpga.py run  my_prog.bin --port COM5   load a program over the UART, boot it, show its output
  python fpga/fpga.py boot --port COM5               boot a program already in RAM, show its output
  python fpga/fpga.py raycast --port COM5            SHaRC cube demo in a window (QSPI Pmod in JA)
  python fpga/fpga.py build                          build the bitstream    (full Vivado only)
  python fpga/fpga.py bake my_prog.bin               put a program into the bitstream (full Vivado only)

`build --trace32` and `program --trace32` are the build with the chip's own JTAG
pins on header JB, at 10 MHz with the chip's boot ROM (fpga/TRACE32.md).

`program` and `run` need only Vivado Lab Edition (or full Vivado) and pyserial.
"""

import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

FPGA = Path(__file__).resolve().parent
REPO = FPGA.parent
TOP = "grouper_nexys4ddr_top"
CORE = "sharc:fpga:grouper_nexys4ddr"
NAME = "sharc_fpga_grouper_nexys4ddr_0.1.0"
WORK = REPO / "build" / NAME          # + <target>-vivado
OUT = FPGA / "build" / "out"          # your own build (gitignored)
OUT_TRACE32 = FPGA / "build" / "out-trace32"
PREBUILT = FPGA / "prebuilt"          # committed build, RAM empty
BAUD = 115200
BAUD_TRACE32 = 19231                  # 10 MHz / 520, as on the chip

# Where Vivado / Vivado Lab Edition get installed. Newest version wins.
SEARCH = [
    "C:/AMDDesignTools/*/Vivado/bin", "C:/AMDDesignTools/*/Vivado_Lab/bin",
    "C:/Xilinx/*/Vivado/bin", "C:/Xilinx/*/Vivado_Lab/bin",
    "C:/Xilinx/Vivado/*/bin", "C:/Xilinx/Vivado_Lab/*/bin",
    "/tools/Xilinx/*/Vivado/bin", "/tools/Xilinx/*/Vivado_Lab/bin",
    "/tools/Xilinx/Vivado/*/bin", "/tools/Xilinx/Vivado_Lab/*/bin",
    "/opt/Xilinx/*/Vivado/bin", "/opt/Xilinx/Vivado/*/bin",
]


def run(cmd, cwd=None):
    cmd = [str(c) for c in cmd]
    print("+", " ".join(cmd), flush=True)
    r = subprocess.run(cmd, cwd=cwd)
    if r.returncode:
        sys.exit(f"failed ({r.returncode}): {cmd[0]}")


def find_tool(names, vivado_bin=None):
    """First of `names` (e.g. vivado, vivado_lab) found under --vivado-bin,
    $VIVADO_BIN, PATH or a standard install folder."""
    dirs = [d for d in (vivado_bin, os.environ.get("VIVADO_BIN")) if d]
    for name in names:
        for d in dirs:
            for ext in ("", ".bat", ".exe"):
                p = Path(d) / (name + ext)
                if p.exists():
                    return str(p)
        for ext in ("", ".bat"):
            p = shutil.which(name + ext)
            if p:
                return p
    found = []
    for pat in SEARCH:
        found += glob.glob(pat)
    for d in sorted(found, reverse=True):          # newest version first
        for name in names:
            for ext in ("", ".bat", ".exe"):
                p = Path(d) / (name + ext)
                if p.exists():
                    return str(p)
    return None


def need_tool(names, vivado_bin, why):
    t = find_tool(names, vivado_bin)
    if not t:
        sys.exit(f"cannot find {' or '.join(names)} ({why}). Pass --vivado-bin <install>/bin "
                 f"or set VIVADO_BIN.")
    return t


def bit_dir(arg=None):
    """Folder holding the bitstream to use: --bitdir, else your own build, else the committed one."""
    for d in ([Path(arg)] if arg else [OUT, PREBUILT]):
        if (d / f"{TOP}.bit").exists():
            return d
    sys.exit(f"no {TOP}.bit in {arg or f'{OUT} or {PREBUILT}'}")


# ---- commands -------------------------------------------------------------

def cmd_ports(a):
    from serial.tools import list_ports
    ports = [p for p in list_ports.comports() if p.hwid and p.hwid != "n/a"]
    for p in ports:
        mark = "   <- FTDI 0403:6010, a Nexys 4 DDR?" if (p.vid, p.pid) == (0x0403, 0x6010) else ""
        print(f"{p.device:14} {p.description}  [{p.hwid}]{mark}")
    if not ports:
        print("no USB serial ports found")
    print("\nThe Nexys 4 DDR is an FTDI FT2232 (0403:6010): one interface is JTAG, the other the "
          "UART. If two ports show for it, the UART is usually the higher-numbered one.")


def cmd_program(a):
    # No prebuilt trace32 bitstream, so never fall back to the 40 MHz one
    where = a.bitdir or (OUT_TRACE32 if a.trace32 else None)
    bit = Path(a.bit) if a.bit else bit_dir(where) / f"{TOP}.bit"
    if not bit.exists():
        sys.exit(f"{bit} not found")
    vivado = need_tool(["vivado_lab", "vivado"], a.vivado_bin, "to program the board")
    run([vivado, "-mode", "batch", "-nojournal", "-nolog",
         "-source", FPGA / "scripts" / "program.tcl", "-tclargs", bit.resolve()])
    print(f"\nprogrammed {bit}\nOpen the serial port at {BAUD_TRACE32 if a.trace32 else BAUD} 8N1 and press CPU_RESET: "
          "the boot ROM prints 'hi'.")


def cmd_run(a):
    # load_fw.py talks to the boot ROM, verifies the load, boots it and then
    # shows what the program prints until Ctrl-C.
    cmd = [sys.executable, REPO / "sw" / "scripts" / "load_fw.py",
           "--port", a.port, "--baud", a.baud, a.image]
    if a.no_boot:
        cmd.append("--no-boot")
    run(cmd)


def cmd_boot(a):
    cmd = [sys.executable, FPGA / "sw" / "boot_ram.py", "--port", a.port, "--baud", a.baud]
    if a.no_wait:
        cmd.append("--no-wait")
    run(cmd)


def cmd_raycast(a):
    # Not `from fpga.sw import ...`: run as a script, `fpga` is this file
    sys.path.insert(0, str(FPGA / "sw"))
    import rc_view
    rc_view.main(a.port, a.scale)


def fusesoc_exe():
    scripts = Path(sys.executable).parent
    for p in (scripts / "fusesoc", scripts / "fusesoc.exe"):
        if p.exists():
            return str(p)
    p = shutil.which("fusesoc")
    if not p:
        sys.exit("fusesoc not found: pip install -r fpga/requirements.txt")
    return p


def cmd_build(a):
    vivado = need_tool(["vivado"], a.vivado_bin, "full Vivado is needed to build; Lab Edition cannot")
    fs = fusesoc_exe()
    conf = REPO / "fusesoc.conf"
    if not conf.exists() or "grouper_soc" not in conf.read_text():
        run([fs, "library", "add", "grouper_soc", "."], cwd=REPO)
    # FuseSoC only writes the Vivado project scripts; Vivado is run from here,
    # not through edalize's Makefile, so no make is needed.
    target = "trace32" if a.trace32 else "nexys4ddr"
    work = WORK / f"{target}-vivado"
    run([fs, "run", "--no-export", f"--target={target}", "--setup", CORE], cwd=REPO)
    run([vivado, "-notrace", "-mode", "batch", "-source", f"{NAME}.tcl"], cwd=work)
    run([vivado, "-notrace", "-mode", "batch", "-source", f"{NAME}_synth.tcl",
         f"{NAME}_run.tcl", f"{NAME}.xpr"], cwd=work)

    impl = max(work.glob(f"*.runs/impl_1/{TOP}.bit"), key=os.path.getmtime).parent
    dest = Path(a.out) if a.out else OUT_TRACE32 if a.trace32 else OUT
    dest.mkdir(parents=True, exist_ok=True)
    for pat in (f"{TOP}.bit", "grouper_nexys4ddr.mmi", "grouper_nexys4ddr_brams.txt",
                f"{TOP}_routed.dcp", "*timing_summary_routed.rpt", "*utilization_placed.rpt"):
        for f in impl.glob(pat):
            shutil.copy2(f, dest)
    print(f"\nimpl run: {impl}\ncopied to: {dest}")
    rpt = next(dest.glob("*timing_summary_routed.rpt"), None)
    if rpt:
        m = re.search(r"WNS\(ns\).*?\n\s*-+.*?\n\s*(\S+)\s+\S+\s+\S+\s+\S+\s+(\S+)", rpt.read_text())
        if m:
            print(f"WNS {m.group(1)} ns, WHS {m.group(2)} ns")


def cmd_bake(a):
    d = bit_dir(a.bitdir)
    if not (d / f"{TOP}_routed.dcp").exists():
        sys.exit(f"{d / (TOP + '_routed.dcp')} not found: bake needs the routed checkpoint from "
                 "your own `fpga.py build` (the committed fpga/prebuilt/ does not carry it)")
    vivado = need_tool(["vivado"], a.vivado_bin, "full Vivado is needed to bake; Lab Edition cannot. "
                       "Load the program over the UART instead: fpga.py run IMAGE --port PORT")
    out = Path(a.out) if a.out else FPGA / "build" / "images" / (Path(a.image).stem + ".bit")
    out.parent.mkdir(parents=True, exist_ok=True)
    run([sys.executable, FPGA / "sw" / "preload.py", a.image, "--method", "dcp", "--run-dir", d,
         "--out", out, "--vivado-bin", Path(vivado).parent])
    print(f"\nwrote {out}\nProgram it with: python fpga/fpga.py program --bit {out}\n"
          "then start it with SW15 up + CPU_RESET, or: python fpga/fpga.py boot --port PORT")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    def vb(p):
        p.add_argument("--vivado-bin", help="Vivado or Vivado Lab bin folder, if not found by itself")

    p = sub.add_parser("ports", help="list serial ports")
    p.set_defaults(fn=cmd_ports)

    p = sub.add_parser("program", help="program the FPGA over USB (Lab Edition is enough)")
    p.add_argument("--bit", help="bitstream (default: fpga/build/out, else fpga/prebuilt)")
    p.add_argument("--bitdir", help="folder holding grouper_nexys4ddr_top.bit")
    p.add_argument("--trace32", action="store_true", help="your own `build --trace32`")
    vb(p)
    p.set_defaults(fn=cmd_program)

    p = sub.add_parser("run", help="load a RAM-linked .bin over the UART and boot it")
    p.add_argument("image")
    p.add_argument("--port", required=True, help="e.g. COM5 or /dev/ttyUSB1")
    p.add_argument("--baud", type=int, default=BAUD, help=f"default {BAUD}; {BAUD_TRACE32} for the trace32 build")
    p.add_argument("--no-boot", action="store_true", help="load and verify only")
    p.set_defaults(fn=cmd_run)

    p = sub.add_parser("boot", help="boot the program already in RAM and show its output")
    p.add_argument("--port", required=True)
    p.add_argument("--baud", type=int, default=BAUD, help=f"default {BAUD}; {BAUD_TRACE32} for the trace32 build")
    p.add_argument("--no-wait", action="store_true", help="send 'B' at once instead of waiting for 'hi'")
    p.set_defaults(fn=cmd_boot)

    p = sub.add_parser("raycast", help="SHaRC cube demo: textures in the QSPI Pmod's flash, picture in a window")
    p.add_argument("--port", required=True)
    p.add_argument("--scale", type=int, default=5, help="window size, times 160x120 (default 5)")
    p.set_defaults(fn=cmd_raycast)

    p = sub.add_parser("build", help="build the bitstream (full Vivado)")
    p.add_argument("--out", help=f"where to copy the results (default {OUT.relative_to(REPO)})")
    p.add_argument("--trace32", action="store_true",
                   help=f"the chip's JTAG pins on header JB, 10 MHz (into {OUT_TRACE32.relative_to(REPO)})")
    vb(p)
    p.set_defaults(fn=cmd_build)

    p = sub.add_parser("bake", help="put a program into the bitstream's RAM (full Vivado)")
    p.add_argument("image")
    p.add_argument("--bitdir", help="folder with the base .bit and routed .dcp (default fpga/build/out)")
    p.add_argument("--out", help="output .bit (default fpga/build/images/<image>.bit)")
    vb(p)
    p.set_defaults(fn=cmd_bake)

    a = ap.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
