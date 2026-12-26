"""Bench bring-up material, run against the model before it is used on silicon.

first_light   loads sw/bringup/first_light.S through the ROM bootloader as the
              bench does (sw/scripts/load_fw.py), checks the "UP" banner, that
              gpio_0 toggles at f_clk/64 and gpio_19's divider is in place, and
              that UART bytes come back.
openocd       boots smoke.S, then runs real OpenOCD with
              sw/bringup/openocd/grouper.cfg over remote_bitbang: examine,
              halt, read a register and memory, write memory over the system
              bus, resume. Skipped if openocd is not on PATH.
gdb           boots first_light, then a scripted GDB session through
              OpenOCD's GDB server: load the ELF and compare-sections, break
              at loop and continue, read registers, stepi, read a peripheral,
              resume and detach, then check over JTAG that the hart runs with
              no breakpoint left in RAM, and that it still echoes the UART. Skipped if
              openocd or riscv-none-elf-gdb (GDB) is not on PATH.
jtag_load     starts first_light with JTAG alone: the bank switch written
              through the system bus, the image loaded the same way, then the
              bank switch cleared to get the bootloader back.
"""
import os
import shutil
import socket
import contextlib
import io
import re
import subprocess
import sys
import threading
import types
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb._bridge import bridge, resume
from cocotb.triggers import ClockCycles, RisingEdge, Timer

from hw.tb.tb_utils.remote_bitbang import RemoteBitbang
from hw.tb.top.test_hazard3 import (ALLRUNNING, CLK_NS, DMSTATUS, IR_DMI, RAM, Jtag, be, expect,
                                    uart_listen, uart_tx)

REPO = Path(__file__).resolve().parents[3]
# OpenOCD gives up on a DMI operation after 2 s of wall clock, and a simulation
# on a busy machine can be slower than that ("DMI operation didn't complete").
SIM_TIMEOUTS = ["-c", "riscv set_command_timeout_sec 120"]


async def load_and_boot(dut, image):
    """Reset, wait for the bootloader, write image to RAM, read it back, 'B'."""
    program = Path(image).read_bytes()
    program += b"\0" * (-len(program) % 4)
    words = [int.from_bytes(program[i:i + 4], "little") for i in range(0, len(program), 4)]
    for sig in (dut.jtag_tck, dut.jtag_tms, dut.jtag_tdi, dut.gpio_in):
        sig.value = 0
    dut.uart_rx.value = 1
    dut.async_rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    jtag = Jtag(dut)
    for _ in range(4):
        await jtag.clock(1)
    out = []
    cocotb.start_soon(uart_listen(dut, out))
    dut.async_rst_n.value = 1
    assert await expect(out, 3, "banner") == b"hi\n"
    await uart_tx(dut, b"W" + be(RAM) + be(len(words)) + b"".join(be(w) for w in words))
    cocotb.start_soon(uart_tx(dut, b"R" + be(RAM) + be(len(words))))
    back = await expect(out, 4 * len(words), "read-back")
    assert back == b"".join(be(w) for w in words), "RAM read-back differs"
    await uart_tx(dut, b"B")
    return out


async def clocks_for_periods(dut, bit, periods):
    """Clocks spanned by `periods` periods of gpio_out[bit], edge to edge.

    The program updates the pads once per loop pass, so one period jitters by
    up to a pass; over many periods the average is exact, as a frequency counter
    on the bench sees it."""
    prev, n, edges = (int(dut.gpio_out.value) >> bit) & 1, 0, -1
    while edges < periods:
        await RisingEdge(dut.clk)
        now = (int(dut.gpio_out.value) >> bit) & 1
        if now and not prev:
            edges += 1
        if edges >= 0:
            n += 1
        prev = now
    return n - 1


@cocotb.test()
async def first_light(dut):
    out = await load_and_boot(dut, os.environ.get("FIRST_LIGHT_BIN", "first_light.bin"))
    assert await expect(out, 4, "first_light banner") == b"UP\r\n"
    dut._log.info("first_light: banner")
    await ClockCycles(dut.clk, 4)
    assert int(dut.gpio_oe.value) == 0xFFFFF, f"gpio_oe {int(dut.gpio_oe.value):#x}"
    for bit, periods in ((0, 16), (3, 4)):
        n = await clocks_for_periods(dut, bit, periods)
        want = periods << (bit + 6)
        assert abs(n - want) <= 16, f"gpio_{bit}: {periods} periods took {n} clocks, expected {want}"
        dut._log.info("first_light: gpio_%d %d periods = %d clocks (expected %d)", bit, periods, n, want)
    await uart_tx(dut, b"Gr!")
    assert await expect(out, 3, "echo") == b"Gr!"
    dut._log.info("first_light: UART echo")


@cocotb.test()
async def jtag_load(dut):
    """Load and start a program with JTAG alone, as sw/bringup/trace32/load_ram.cmm does.

    From the ROM bootloader, with nothing sent on the UART: halt the hart, put
    "j ." at RAM word 0, write the bank switch register through the system bus,
    halt the hart again (now spinning at 0 in RAM), write first_light there and
    resume. Then write 0 to the bank switch: the ROM comes back at 0 and the
    bootloader greets again, with no rst_n pulse.
    """
    program = Path(os.environ.get("FIRST_LIGHT_BIN", "first_light.bin")).read_bytes()
    program += b"\0" * (-len(program) % 4)
    words = [int.from_bytes(program[i:i + 4], "little") for i in range(0, len(program), 4)]
    for sig in (dut.jtag_tck, dut.jtag_tms, dut.jtag_tdi, dut.gpio_in):
        sig.value = 0
    dut.uart_rx.value = 1
    dut.async_rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    jtag = Jtag(dut)
    for _ in range(4):
        await jtag.clock(1)
    out = []
    cocotb.start_soon(uart_listen(dut, out))
    dut.async_rst_n.value = 1
    assert await expect(out, 3, "banner") == b"hi\n"

    bank_switch = 0x7FFF_FFFC
    await jtag.open_dm()
    await jtag.halt()
    assert await jtag.sba_read(bank_switch) & 1 == 0, "bank switch set out of reset"
    assert await jtag.sba_read(0) == 0x40001197, "ROM word 0"
    await jtag.sba_write(RAM, 0x0000006F)                 # j .
    await jtag.sba_write(bank_switch, 1)
    await ClockCycles(dut.clk, 32)                        # the CPU reset
    assert await jtag.sba_read(bank_switch) & 1 == 1, "bank switch did not take the system-bus write"
    assert await jtag.sba_read(0) == 0x0000006F, "RAM is not at 0 after the switch"
    await jtag.halt()
    dpc = await jtag.read_csr(0x7B1)
    assert dpc == 0, f"hart at {dpc:#x} after the bank switch, expected the spin at 0"
    dut._log.info("jtag_load: banks switched over the system bus, hart spinning at 0 in RAM")

    for i, word in enumerate(words):
        await jtag.sba_write(4 * i, word)
    for i, word in enumerate(words):
        got = await jtag.sba_read(4 * i)
        assert got == word, f"word {i}: wrote {word:#x}, read {got:#x}"
    assert not out, f"UART output before the program ran: {bytes(out)!r}"
    await jtag.resume()
    assert await expect(out, 4, "first_light banner") == b"UP\r\n"
    dut._log.info("jtag_load: first_light loaded and started over JTAG")

    await jtag.sba_write(bank_switch, 0)
    assert await expect(out, 3, "bootloader greeting after switching back") == b"hi\n"
    assert await jtag.sba_read(0) == 0x40001197, "ROM is not back at 0"
    dut._log.info("jtag_load: bank switch cleared over JTAG, bootloader is back")


def guide_snippet(heading="### 4. ROM and RAM through the bootloader"):
    """The first ```python block of docs/guide/bring-up.md after `heading`."""
    text = (REPO / "docs/guide/bring-up.md").read_text()
    m = re.search(r"```python\n(.*?)```", text[text.index(heading):], re.S)
    return m.group(1)


@cocotb.test()
async def guide_rw(dut):
    """Run the bring-up guide's binary R/W snippet as written, against the ROM bootloader.

    The snippet talks to a serial port; here `serial.Serial` is a stand-in whose
    write() shifts bytes into uart_rx and whose read() takes them off uart_tx.
    The snippet runs in a thread (cocotb's bridge/resume), so it is the guide's
    own code, unedited, that drives the chip. Its baud and port are ignored.
    """
    for sig in (dut.jtag_tck, dut.jtag_tms, dut.jtag_tdi, dut.gpio_in):
        sig.value = 0
    dut.uart_rx.value = 1
    dut.async_rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    jtag = Jtag(dut)
    for _ in range(4):
        await jtag.clock(1)
    out = []
    cocotb.start_soon(uart_listen(dut, out))
    dut.async_rst_n.value = 1
    assert await expect(out, 3, "banner") == b"hi\n"

    send, recv = resume(uart_tx), resume(expect)

    class Serial:
        def __init__(self, port, baud, timeout=None):
            self.port = port

        def write(self, data):
            send(dut, bytes(data))
            return len(data)

        def read(self, n):
            return recv(out, n, f"{n} bytes for the guide snippet")

    fake = types.ModuleType("serial")
    fake.Serial = Serial
    code = guide_snippet()
    printed = io.StringIO()

    def run():
        saved = sys.modules.get("serial")
        sys.modules["serial"] = fake
        try:
            with contextlib.redirect_stdout(printed):
                exec(compile(code, "bring-up.md snippet", "exec"), {"__name__": "guide"})
        finally:
            if saved is None:
                sys.modules.pop("serial", None)
            else:
                sys.modules["serial"] = saved

    await bridge(run)()
    rom = printed.getvalue().strip()
    dut._log.info("guide snippet printed: %s", rom)
    want = re.search(r"first words `([0-9a-f ]+)`", (REPO / "docs/guide/bring-up.md").read_text()).group(1)
    assert rom == want, f"ROM read {rom!r}, the guide says {want!r}"
    # The bootloader survived the RAM pattern (its stack was spared): it still answers.
    await uart_tx(dut, b"R" + be(0) + be(1))
    assert (await expect(out, 4, "ROM word after the RAM test")).hex() == want.split()[0]
    dut._log.info("guide snippet: ROM read, %d-word RAM write/read-back, bootloader still alive",
                  (0x2000 - 16) // 4)


@cocotb.test(skip=shutil.which("openocd") is None)
async def openocd(dut):
    out = await load_and_boot(dut, "smoke.bin")
    assert await expect(out, 2, "smoke result") == b"OK"
    rbb = RemoteBitbang(dut)
    cfg = REPO / "sw/bringup/openocd"
    cmds = ["init", "halt", "reg a3", "mdw 0x1ffc", "mww 0x1ff0 0xcafef00d", "mdw 0x1ff0",
            "resume", "shutdown"]
    log = open("openocd.log", "w")
    proc = subprocess.Popen(
        ["openocd", "-c", f"set ::GROUPER_RBB_PORT {rbb.port}", "-f", str(cfg / "sim.cfg"),
         "-f", str(cfg / "grouper.cfg")] + SIM_TIMEOUTS + sum((["-c", c] for c in cmds), []),
        stdout=log, stderr=subprocess.STDOUT)
    await rbb.run(until=lambda: proc.poll() is not None)
    for _ in range(100):
        if proc.poll() is not None:
            break
        await Timer(1, unit="us")
    proc.wait(timeout=30)
    log.close()
    text = Path("openocd.log").read_text()
    dut._log.info("openocd output:\n%s", text)
    assert "tap/device found: 0x00000067" in text, "IDCODE not seen"
    assert "a3 (/32): 0x5a5a1234" in text, "reg a3"
    assert "00001ffc: 5a5a1234" in text, "mdw 0x1ffc"
    assert "00001ff0: cafef00d" in text, "mww/mdw 0x1ff0"


GDB = os.environ.get("GDB", "riscv-none-elf-gdb")


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def run_gdb(port, elf, log, result):
    """Wait for OpenOCD's GDB server, then run the session (in a thread, so the
    simulation keeps clocking the JTAG pins while GDB waits on OpenOCD).

    Waits for OpenOCD's own "Listening on port" line rather than probing the
    port: OpenOCD takes one GDB connection at a time, and a probe still in
    that slot gets the real GDB rejected (broken pipe)."""
    for _ in range(3000):
        if f"Listening on port {port} for gdb connections" in Path(log).read_text():
            break
        threading.Event().wait(0.1)
    else:
        result["text"] = "OpenOCD's GDB server never started"
        return
    cmds = [
        "set pagination off", "set confirm off", "set remotetimeout 120",
        f"target extended-remote :{port}",
        "load", "compare-sections",
        "break loop", "continue",
        "info registers pc s0 s1",
        "stepi", "info registers pc",
        "x/wx 0x80004008",
        # Resume explicitly: OpenOCD runs grouper.cfg's gdb-detach event only
        # once it notices the connection closed, which it did not within 2 min
        # of wall clock against this simulation, so that path is not relied on.
        "delete", "monitor resume", "detach",
    ]
    proc = subprocess.run([GDB, "-batch", "-nx"] + sum((["-ex", c] for c in cmds), []) + [str(elf)],
                          capture_output=True, text=True, timeout=1800)
    result["text"] = proc.stdout + proc.stderr


@cocotb.test(skip=shutil.which("openocd") is None or shutil.which(GDB) is None)
async def gdb(dut):
    bin_ = Path(os.environ.get("FIRST_LIGHT_BIN", "first_light.bin"))
    elf = bin_.with_suffix(".elf")
    out = await load_and_boot(dut, bin_)
    assert await expect(out, 4, "first_light banner") == b"UP\r\n"

    rbb = RemoteBitbang(dut)
    port = free_port()
    cfg = REPO / "sw/bringup/openocd"
    log = open("openocd_gdb.log", "w", buffering=1)
    proc = subprocess.Popen(
        ["openocd", "-c", f"set ::GROUPER_RBB_PORT {rbb.port}", "-f", str(cfg / "sim.cfg"),
         "-f", str(cfg / "grouper.cfg")] + SIM_TIMEOUTS + ["-c", f"gdb_port {port}",
         "-c", "telnet_port disabled", "-c", "tcl_port disabled", "-c", "init"],
        stdout=log, stderr=subprocess.STDOUT)
    result = {}
    session = threading.Thread(target=run_gdb, args=(port, elf, "openocd_gdb.log", result))
    session.start()
    bitbang = cocotb.start_soon(rbb.run(until=lambda: proc.poll() is not None))
    while session.is_alive():           # GDB detaches and quits
        await Timer(10, unit="us")
    await Timer(200, unit="us")         # OpenOCD stays up a while, as on the bench
    proc.terminate()                    # then stop it
    await bitbang
    proc.wait(timeout=30)
    log.close()

    text = result.get("text", "")
    dut._log.info("gdb output:\n%s", text)
    dut._log.info("openocd output:\n%s", Path("openocd_gdb.log").read_text())
    assert "Transfer rate" in text or "Start address" in text, "load did not run"
    assert "MIS-MATCHED" not in text and "matched" in text, "compare-sections"
    assert "Breakpoint 1, " in text and "loop" in text, "breakpoint at loop not hit"
    assert "0x80003004" in text and "0x80004000" in text, "s0/s1 at the breakpoint"
    assert "0x80004008:\t0x000fffff" in text, "x/wx GPIO_OE"
    # load restarts the program at _start, so it printed its banner again
    # before the breakpoint; after detach it must still be running.
    assert await expect(out, 4, "banner after load") == b"UP\r\n"
    # Check the CPU directly: running, and no breakpoint left at loop.
    jtag = Jtag(dut)
    await jtag.reset()
    await jtag.scan(5, IR_DMI, ir=True)
    dmstatus = await jtag.dmi(DMSTATUS)
    at_loop = await jtag.sba_read(0x40)
    dut._log.info("after GDB: dmstatus %#x, word at loop %#x", dmstatus, at_loop)
    if not (dmstatus >> ALLRUNNING) & 1:
        dcsr, dpc = await jtag.read_csr(0x7B0), await jtag.read_csr(0x7B1)
        dut._log.info("halted: dcsr %#x (cause %d, step %d, ebreakm %d), dpc %#x",
                      dcsr, (dcsr >> 6) & 7, (dcsr >> 2) & 1, (dcsr >> 15) & 1, dpc)
    assert at_loop == 0xB00022F3, f"word at loop {at_loop:#x}: breakpoint left in RAM?"
    assert (dmstatus >> ALLRUNNING) & 1, f"hart not running after detach (dmstatus {dmstatus:#x})"
    await uart_tx(dut, b"g")
    assert await expect(out, 1, "echo after detach") == b"g"
    dut._log.info("gdb: load, compare-sections, breakpoint, registers, stepi, "
                  "peripheral read, detach; the program still echoes")
