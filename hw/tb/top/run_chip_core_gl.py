#!/usr/bin/env python3
"""Build and run the macro-level GLS with Icarus + cocotb.

    PDK_ROOT=/foss/pdks python3 hw/tb/top/run_chip_core_gl.py \\
        --netlist <run>/final/nl/grouper_soc_chip_core.nl.v [--sdf <corner>.sdf]

With --fw it instead runs sw/tests firmware on the netlist (needs the RISC-V GCC):

    ... --fw uart_echo,gpio_regs,gpio_echo,spi_m

With --jtag it runs the Hazard3 debug tests on the netlist
(hw/tb/top/test_hazard3_gl.py): on the running ROM bootloader, halt, read
registers, write and read memory and GPIO over the system bus, hart reset,
ndmreset and dmihardreset. --jtag works with --sdf.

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
import shutil
import subprocess
import sys
from pathlib import Path

from cocotb_tools.runner import get_results, get_runner

REPO = Path(__file__).resolve().parents[3]
TOP = "grouper_soc_chip_core"
FW_BAUD = "625000"
NUM_GPIO = 20
NUM_SRAM = 8          # two banks of four byte lanes (hw/rtl/ram_ss.sv)


def fw_wrapper(netlist):
    """gl_fw_top: the netlist behind the port names test_soc.py drives."""
    srams = re.findall(r"gf180mcu_ocd_ip_sram__sram1024x8m8wm1\s+\\\S*gen_sram\[\d\]", netlist.read_text())
    assert len(srams) == NUM_SRAM, f"expected {NUM_SRAM} SRAM macros, found {len(srams)}"
    # JTAG comes out to the test (test_chip_core_gl_fw loads the image over it).
    pins = [".clk(clk)", ".rst_n(async_rst_n)", ".uart_rx(uart_rx)",
            ".uart_tx_OUT(uart_tx)", ".uart_tx_IN(uart_tx)",
            ".jtag_tck(jtag_tck)", ".jtag_tms(jtag_tms)", ".jtag_tdi(jtag_tdi)",
            ".jtag_tdo_OUT(jtag_tdo)", ".jtag_tdo_IN(jtag_tdo)"]
    for n in range(NUM_GPIO):
        pins.append(f".gpio_{n}_IN(gpio_in[{n}])")
        for suffix in ("OUT", "OE", "IE", "PU", "PD", "CS", "SL"):
            pins.append(f".gpio_{n}_{suffix}(gpio_{suffix.lower()}[{n}])")
    vectors = ", ".join(f"gpio_{s}" for s in ("out", "oe", "ie", "pu", "pd", "cs", "sl"))
    return f"""`timescale 1ns/1ps
module gl_fw_top (
  input clk, input async_rst_n, input uart_rx, output uart_tx,
  input jtag_tck, input jtag_tms, input jtag_tdi, output jtag_tdo,
  input [{NUM_GPIO - 1}:0] gpio_in, output [{NUM_GPIO - 1}:0] {vectors}
);
  {TOP} u_core (
    {", ".join(pins)}
  );
endmodule
"""


def jtag_wrapper():
    """gl_jtag_top: the netlist behind grouper_soc_top's port names, which
    test_hazard3.py drives."""
    pins = [".clk(clk)", ".rst_n(async_rst_n)", ".uart_rx(uart_rx)",
            ".uart_tx_OUT(uart_tx)", ".uart_tx_IN(uart_tx)",
            ".jtag_tck(jtag_tck)", ".jtag_tms(jtag_tms)", ".jtag_tdi(jtag_tdi)",
            ".jtag_tdo_OUT(jtag_tdo)", ".jtag_tdo_IN(jtag_tdo)"]
    pins += [f".gpio_{n}_IN(gpio_in[{n}]), .gpio_{n}_OUT(gpio_out[{n}])" for n in range(NUM_GPIO)]
    return f"""`timescale 1ns/1ps
module gl_jtag_top (
  input clk, input async_rst_n, input uart_rx, output uart_tx,
  input jtag_tck, input jtag_tms, input jtag_tdi, output jtag_tdo,
  input [{NUM_GPIO - 1}:0] gpio_in, output [{NUM_GPIO - 1}:0] gpio_out
);
  {TOP} u_core (
    {", ".join(pins)}
  );
endmodule
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--netlist", required=True, type=Path)
    ap.add_argument("--build-dir", type=Path, default=REPO / "build" / "gl")
    ap.add_argument("--testcase", default=None, help="run a single test")
    ap.add_argument("--waves", action="store_true")
    ap.add_argument("--flop-init", default="0,1,random",
                    help="comma list of 0, 1, random: power-up value of the flops")
    ap.add_argument("--seed", type=int, default=1, help="seed for --flop-init random")
    ap.add_argument("--fw", default=None, help="comma list of sw/tests firmware to run")
    ap.add_argument("--jtag", action="store_true", help="run the Hazard3 JTAG debug tests")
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
        # Icarus also stops on the empty top-level block that leaves behind and on
        # the SRAM's conditional arcs, so drop both blocks (the SRAM model's own
        # delays apply).
        sdf = build / "cells_only.sdf"
        header, *cells = args.sdf.read_text().split("\n (CELL\n")
        tail = "\n)\n"
        cells[-1] = cells[-1].rstrip().removesuffix(")").rstrip()
        kept = [re.sub(r"(?m)^  \(INSTANCE .*$", lambda m: re.sub(r"\\([.\[\]])", "_", m[0]), c)
                for c in cells
                if f'(CELLTYPE "{TOP}")' not in c and "gf180mcu_ocd_ip_sram" not in c]
        sdf.write_text("\n (CELL\n".join([header, *kept]) + tail)
        # Icarus cannot look up SDF instances whose flattened names contain
        # . or [ ] so rename them to _ in a netlist copy, matching the SDF above.
        netlist = build / "sdf_netlist.v"
        netlist.write_text(re.sub(
            r"\\(\S+)(?=\s)", lambda m: re.sub(r"[.\[\]]", "_", "\\" + m[1]),
            args.netlist.read_text()))
        sources[3] = netlist
        # The netlist's instance path: under a wrapper it is <wrapper>.u_core.
        scope = "gl_jtag_top.u_core" if args.jtag else "gl_fw_top.u_core" if args.fw else TOP
        top = build / "gl_sdf.v"
        top.write_text(f'module gl_sdf; initial $sdf_annotate("{sdf}", {scope}); endmodule\n')
        sources.append(top)
        build_args += ["-gspecify", "-s", "gl_sdf"]
    else:
        # Passed raw: cocotb versions disagree on how `defines=` values are quoted.
        build_args += ["-gno-specify", "-DFUNCTIONAL", "-DUNIT_DELAY=#0"]

    if args.fw:
        if args.sdf:
            sys.exit("--fw does not support --sdf")
        wrapper = build / "gl_fw_top.v"
        wrapper.write_text(fw_wrapper(args.netlist))
        sources.append(wrapper)
    if args.jtag:
        if args.fw:
            sys.exit("--jtag and --fw are separate runs")
        wrapper = build / "gl_jtag_top.v"
        wrapper.write_text(jtag_wrapper())
        sources.append(wrapper)
    top = "gl_fw_top" if args.fw else "gl_jtag_top" if args.jtag else TOP

    runner = get_runner("icarus")
    runner.build(
        sources=sources,
        hdl_toplevel=top,
        build_dir=build / "sim_build",
        build_args=build_args,
        timescale=("1ns", "1ps"),
        always=True,
    )
    os.environ.setdefault("PYTHONPATH", str(REPO))

    summary, bad = [], False
    for fw in args.fw.split(",") if args.fw else [None]:
        test_dir = build
        env = {}
        if args.jtag:
            env = {"HZ_BIT_NS": "52083"}     # 19200 baud, the netlist's ROM
        if fw:
            test_dir = build / f"fw_{fw}"
            test_dir.mkdir(exist_ok=True)
            # A netlist with no QSPI is the GROUPER_LITE build.
            lite = "u_periph_ss.u_qspi." not in args.netlist.read_text()
            subprocess.run(
                [str(REPO / "sw/scripts/build_fw.sh"), "--test", fw, "--link", "ram",
                 "--baud", FW_BAUD, "--no-disasm"], cwd=REPO, check=True,
                env={**os.environ, "FW_LITE": "1" if lite else "0"})
            # build_fw.sh only publishes into FuseSoC work roots, so copy by hand.
            for name in ("firmware.bin", "uart_baud.txt", "fw_id.txt"):
                shutil.copy(REPO / "sw/build" / name, test_dir / name)
            env = {"FW_TEST": fw, "PAD_CTRLS_TIED": "1" if lite else "0"}
        for init in args.flop_init.split(","):
            label = f"{fw} " if fw else ""
            results = test_dir / f"results_{init}.xml"
            try:
                runner.test(
                    hdl_toplevel=top,
                    test_module=("hw.tb.top.test_chip_core_gl_fw" if fw else
                                 "hw.tb.top.test_hazard3_gl" if args.jtag else
                                 "hw.tb.top.test_chip_core_gl"),
                    testcase=args.testcase,
                    build_dir=build / "sim_build",
                    test_dir=test_dir,
                    results_xml=str(results),
                    plusargs=[f"+flop_init={init}", f"+flop_seed={args.seed}"],
                    extra_env=env,
                    waves=args.waves,
                )
                total, failed = get_results(results)
            except (RuntimeError, SystemExit):
                total, failed = 0, 0        # the simulator died without results
            bad |= failed != 0 or total == 0
            summary.append(f"{label}flop_init={init}: {total - failed}/{total} passed")
    print("\n".join(["===== GLS summary ====="] + summary), flush=True)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
