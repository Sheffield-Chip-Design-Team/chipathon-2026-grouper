"""Hazard3: boot through the ROM bootloader, then debug over JTAG.

hazard3_boot_and_debug   halt, register and system-bus reads, resume
hazard3_debug_resets     hart reset with halt-on-reset, and ndmreset: only the
                         CPU is reset, it restarts at 0x0, and the bank switch
                         and peripherals keep their state (V-CPUSS-CHK-014)
hazard3_dmihardreset     a busy DMI is recovered through dtmcs without
                         resetting the hart (V-CPUSS-CHK-015)
"""
import os

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

from hw.tb.tb_utils.jtag import *  # noqa: F401,F403  (Jtag and the DMI register names)

CLK_NS = 100                 # 10 MHz
# 625000 baud, as build_bootloader.sh is given. The gate-level run sets 52083
# (19200 baud, the ROM in the netlist) through HZ_BIT_NS.
BIT_NS = int(os.environ.get("HZ_BIT_NS", "1600"))
RAM = 0x4000_0000            # RAM before the bank switch
BANK_SWITCH = 0x7FFF_FFFC
GPIO_OUT = 0x8000_4000

async def uart_tx(dut, data):
    for byte in data:
        for bit in [0] + [(byte >> i) & 1 for i in range(8)] + [1]:
            dut.uart_rx.value = bit
            await Timer(BIT_NS, unit="ns")


async def uart_listen(dut, out):
    while True:
        await FallingEdge(dut.uart_tx)
        await Timer(BIT_NS * 3 // 2, unit="ns")
        byte = 0
        for i in range(8):
            byte |= int(dut.uart_tx.value) << i
            await Timer(BIT_NS, unit="ns")
        out.append(byte)


async def expect(out, n, what):
    """Wait for n bytes and take them: up to 5 ms of simulated time, or twice
    the time n bytes take on the line, whichever is longer."""
    for _ in range(max(5_000_000, 20 * n * BIT_NS) // BIT_NS):
        if len(out) >= n:
            got = bytes(out[:n])
            del out[:n]
            return got
        await Timer(BIT_NS, unit="ns")
    raise AssertionError(f"timeout waiting for {what}: got {bytes(out)!r}")


def be(x):
    return x.to_bytes(4, "big")


async def boot(dut):
    """Reset the SoC, load smoke.bin over the UART and run it to "OK".

    Returns the JTAG driver and the UART receive buffer.
    """
    program = open("smoke.bin", "rb").read()
    program += b"\0" * (-len(program) % 4)
    words = [int.from_bytes(program[i:i + 4], "little") for i in range(0, len(program), 4)]

    for sig in (dut.jtag_tck, dut.jtag_tms, dut.jtag_tdi, dut.gpio_in):
        sig.value = 0
    dut.uart_rx.value = 1
    dut.async_rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    # Clock TCK while reset is held. In silicon the async reset is level
    # sensitive; in simulation the TCK-domain flops need an edge to take it,
    # because rst_n has never fallen from its initial 0.
    jtag = Jtag(dut)
    for _ in range(4):
        await jtag.clock(1)
    out = []
    cocotb.start_soon(uart_listen(dut, out))
    dut.async_rst_n.value = 1

    assert await expect(out, 3, "banner") == b"hi\n"
    dut._log.info("bootloader is up")

    await uart_tx(dut, b"W" + be(RAM) + be(len(words)) + b"".join(be(w) for w in words))
    cocotb.start_soon(uart_tx(dut, b"R" + be(RAM) + be(len(words))))
    back = await expect(out, 4 * len(words), "read-back")
    assert back == b"".join(be(w) for w in words), "RAM read-back differs"
    dut._log.info("loaded and verified %d words", len(words))

    await uart_tx(dut, b"B")
    result = await expect(out, 2, "program output")
    if result == b"NO":
        result += await expect(out, 1, "check number")
    assert result == b"OK", f"program reported {result!r}"
    dut._log.info("program passed its memory and trap checks")
    return jtag, out


@cocotb.test()
async def hazard3_boot_and_debug(dut):
    jtag, out = await boot(dut)

    await jtag.reset()
    idcode = await jtag.scan(32, 0)          # IDCODE is selected after reset
    assert idcode == 0x67, f"IDCODE {idcode:#x}"
    await jtag.scan(5, 0x11, ir=True)        # DMI

    await jtag.dmi(0x10, 0x0000_0001, write=True)       # dmactive
    await jtag.dmi(0x10, 0x8000_0001, write=True)       # haltreq
    await jtag.wait_status(9)                           # allhalted
    await jtag.dmi(0x10, 0x0000_0001, write=True)
    dut._log.info("halted over JTAG")

    a3 = await jtag.read_gpr(13)
    assert a3 == 0x5A5A_1234, f"a3 = {a3:#x}"

    await jtag.dmi(0x38, 0x0014_0000, write=True)       # sbcs: 32-bit, read on address
    await jtag.dmi(0x39, 0x0000_1FFC, write=True)       # sbaddress0
    word = await jtag.dmi(0x3C)
    assert word == 0x5A5A_1234, f"system bus read = {word:#x}"
    dut._log.info("register and memory read over JTAG")

    await jtag.dmi(0x10, 0x4000_0001, write=True)       # resumereq
    await jtag.wait_status(17)                          # allresumeack
    dut._log.info("resumed")


async def expect_rerun(dut, out, why):
    """The program restarts from 0x0 in RAM and prints "OK" again."""
    result = await expect(out, 2, f"program output after {why}")
    assert result == b"OK", f"after {why} the program reported {result!r}"


async def check_kept(jtag, gpio, why):
    """A CPU-only reset leaves the bank switch and the peripherals alone."""
    bank = await jtag.sba_read(BANK_SWITCH)
    assert bank & 1 == 1, f"bank switch register {bank:#x} after {why}"
    got = await jtag.sba_read(GPIO_OUT)
    assert got == gpio, f"GPIO_OUT {got:#x} after {why}, wrote {gpio:#x}"


@cocotb.test()
async def hazard3_debug_resets(dut):
    """Hart reset (halting on reset) and ndmreset reset only the CPU."""
    jtag, out = await boot(dut)
    await jtag.open_dm()

    # Peripheral state to carry across the resets.
    gpio = 0x000A_5A5A
    await jtag.sba_write(GPIO_OUT, gpio)
    await check_kept(jtag, gpio, "the system-bus write")

    # Hart reset with halt-on-reset: the hart stops on its first instruction.
    await jtag.dmi(DMCONTROL, DMACTIVE | SETRESETHALTREQ, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE | HARTRESET, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    await jtag.wait_status(ALLHAVERESET)
    await jtag.wait_status(ALLHALTED)
    dpc = await jtag.read_csr(DPC)
    assert dpc == 0, f"halted after hart reset at {dpc:#x}, not 0x0"
    dut._log.info("hart reset: halted at 0x0")
    await check_kept(jtag, gpio, "hart reset")

    await jtag.dmi(DMCONTROL, DMACTIVE | ACKHAVERESET | CLRRESETHALTREQ, write=True)
    assert not await jtag.status(ALLHAVERESET), "havereset did not clear"
    assert not out, f"UART output while halted: {bytes(out)!r}"
    await jtag.dmi(DMCONTROL, DMACTIVE | RESUMEREQ, write=True)
    await jtag.wait_status(ALLRESUMEACK)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    await expect_rerun(dut, out, "hart reset")
    dut._log.info("hart reset: resumed and the program ran again")

    # ndmreset: the CPU restarts at 0x0 and runs without being halted.
    await jtag.dmi(DMCONTROL, DMACTIVE | NDMRESET, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    await expect_rerun(dut, out, "ndmreset")
    assert await jtag.status(ALLRUNNING), "hart not running after ndmreset"
    await check_kept(jtag, gpio, "ndmreset")
    dut._log.info("ndmreset: the program ran again; bank switch and GPIO kept")


@cocotb.test()
async def hazard3_dmihardreset(dut):
    """A busy DMI is recovered through dtmcs, and the hart is not reset."""
    jtag, out = await boot(dut)
    await jtag.open_dm()

    # With TCK as fast as the system clock, capturing the DMI register three
    # TCKs after an update finds the access still crossing into the DM: the
    # DTM reports busy and latches it as a sticky error.
    jtag.half_ns = 50
    await jtag.scan(41, (DMSTATUS << 34) | 1)
    first = await jtag.scan(41, 0)
    assert first & 3 == 3, f"DMI op status {first & 3}, expected busy (3)"
    jtag.half_ns = 500
    for _ in range(20):
        await jtag.clock(0)
    sticky = await jtag.scan(41, 0)
    assert sticky & 3 == 3, f"busy did not stick: op status {sticky & 3}"

    await jtag.scan(5, IR_DTMCS, ir=True)
    dtmcs = await jtag.scan(32, (1 << 17) | (1 << 16))   # dmihardreset, dmireset
    dtmcs = await jtag.scan(32, 0)
    assert (dtmcs >> 10) & 3 == 0, f"dtmcs.dmistat {(dtmcs >> 10) & 3} after reset"
    assert dtmcs & 0xF == 1, f"dtmcs.version {dtmcs & 0xF}"
    await jtag.scan(5, IR_DMI, ir=True)

    # The DMI works again, and the hart neither reset nor stopped.
    assert await jtag.status(ALLRUNNING), "hart not running"
    assert not await jtag.status(ALLHAVERESET), "the hart was reset"
    await Timer(500, unit="us")
    assert not out, f"UART output, so the program restarted: {bytes(out)!r}"
    dut._log.info("dmihardreset cleared a busy DMI; the hart kept running")
