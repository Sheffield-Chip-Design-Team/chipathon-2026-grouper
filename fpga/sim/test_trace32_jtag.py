"""The JTAG side of what TRACE32 does, on the trace32 build through header JB.

The sequences are the ones drawn for SYStem.Option.ResetMode in Lauterbach's
"RISC-V Debugger and Trace" manual. They show what the chip answers; whether
TRACE32 copes with the answer is for the board.

first_contact   sw/bringup/trace32/first_contact.cmm: IDCODE, ROM and both RAM
                banks over the system bus, halt, pc, sp, misa, step, resume
hartrst_up      SYStem.Up with HartRST: the hart stops at 0
srst_up         SYStem.Up with SRST: the halt request is sent while rst_n is low,
                and rst_n resets the TAP and the debug module, so it is lost
srst_attach     what grouper.cmm SRST does instead: pulse, then connect again
progbuf_bank_switch   the bank switch stored by the hart through the program
                buffer leaves the debug module busy; dmactive 0 then 1 clears it
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import Timer

from hw.tb.tb_utils.jtag import (ABSTRACTCS, ALLHALTED, ALLRUNNING, COMMAND, DATA0, DMACTIVE, DMCONTROL,
                                 DMSTATUS, DPC, HARTRESET, IR_DMI, PROGBUF0, Jtag)
from hw.tb.top.test_hazard3 import CLK_NS, expect, uart_listen

HALTREQ = 1 << 31
DCSR = 0x7B0
ROM0 = 0x40001197


async def start(dut):
    for sig in (dut.jtag_tck, dut.gpio_in, dut.btnl, dut.loop, dut.spi_ext):
        sig.value = 0
    dut.jtag_tms.value = dut.jtag_tdi.value = dut.uart_rx.value = 1
    dut.async_rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    out = []
    # TCK while reset is held: rst_n is low from time 0, so the simulator sees
    # no edge on it (as in hw/tb/top/test_hazard3.py)
    for _ in range(4):
        await Jtag(dut).clock(1)
    cocotb.start_soon(uart_listen(dut, out))
    dut.async_rst_n.value = 1
    assert await expect(out, 3, "banner") == b"hi\n"
    return Jtag(dut), out


@cocotb.test()
async def first_contact(dut):
    jtag, _ = await start(dut)
    await jtag.reset()
    assert await jtag.scan(32, 0) == 0x67
    assert await jtag.scan(33, 1) >> 32 == 1, "more than one TAP or a wrong DR length"
    await jtag.open_dm()
    assert await jtag.status(ALLRUNNING)
    rom = [await jtag.sba_read(4 * i) for i in range(4)]
    assert rom == [0x40001197, 0x80018193, 0x40002117, 0xFE810113], [hex(w) for w in rom]
    for addr, word in ((0x4000_0000, 0xA5A5A5A5), (0x4000_1000, 0x5A5A5A5A)):
        await jtag.sba_write(addr, word)
    assert await jtag.sba_read(0x4000_0000) == 0xA5A5A5A5
    assert await jtag.sba_read(0x4000_1000) == 0x5A5A5A5A
    await jtag.halt()
    pc, sp, misa = [await f for f in (jtag.read_csr(DPC), jtag.read_gpr(2), jtag.read_csr(0x301))]
    dut._log.info("pc %#x sp %#x misa %#x mvendorid %#x", pc, sp, misa, await jtag.read_csr(0xF11))
    assert pc < 0x400 and 0x40001F00 < sp <= 0x40002000 and misa >> 30 == 1
    # Step: dcsr.step through s0 and the program buffer, then resume
    dcsr = await jtag.read_csr(DCSR)
    await write_csr(jtag, DCSR, dcsr | 4)
    await jtag.resume()
    await jtag.wait_status(ALLHALTED)
    assert (await jtag.read_csr(DCSR) >> 6) & 7 == 4, "not halted by the step"
    await write_csr(jtag, DCSR, dcsr & ~4)
    await jtag.resume()
    assert await jtag.status(ALLRUNNING)


async def write_csr(jtag, csr, value):
    s0 = await jtag.read_gpr(8)
    await jtag.dmi(0x04, value, write=True)
    await jtag.dmi(0x20, 0x0004_1073 | (csr << 20), write=True)       # csrw csr, s0
    await jtag.dmi(0x21, 0x0010_0073, write=True)                     # ebreak
    await jtag.abstract(0x0023_1008 | (1 << 18))                      # s0 = data0, then run
    await jtag.dmi(0x04, s0, write=True)
    await jtag.abstract(0x0023_1008)


@cocotb.test()
async def hartrst_up(dut):
    jtag, out = await start(dut)
    await jtag.open_dm()
    await jtag.dmi(DMCONTROL, DMACTIVE | HARTRESET, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE | HARTRESET | HALTREQ, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE | HALTREQ, write=True)
    await jtag.wait_status(ALLHALTED)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    pc = await jtag.read_csr(DPC)
    assert pc == 0, f"stopped at {pc:#x}"
    assert not out


async def srst(dut, during=None):
    dut.async_rst_n.value = 0
    await Timer(20, "us")
    if during:
        await during()
    dut.async_rst_n.value = 1
    await Timer(100, "us")


@cocotb.test()
async def srst_up(dut):
    jtag, out = await start(dut)
    await jtag.open_dm()

    async def halt_request():
        await jtag.scan(41, (DMCONTROL << 34) | ((HALTREQ | DMACTIVE) << 2) | 2)

    await srst(dut, halt_request)
    # As drawn, the request is still being sent after the release
    await halt_request()
    raw = await jtag.scan(41, (DMSTATUS << 34) | 1)
    dut._log.info("scan after the pulse, TAP not reset: %#x", raw)
    # The bootloader runs: the hart was not stopped
    assert await expect(out, 3, "banner") == b"hi\n"
    # and the debug module is inactive until the TAP and DM are set up again
    await jtag.reset()
    await jtag.scan(5, IR_DMI, ir=True)
    assert await jtag.dmi(DMCONTROL) & (DMACTIVE | HALTREQ) == 0, "debug module kept its state"
    dut._log.info("srst_up: halt request lost, hart running")


@cocotb.test()
async def srst_attach(dut):
    jtag, out = await start(dut)
    await jtag.open_dm()
    await jtag.sba_write(0x8000_4000, 0x5A)             # GPIO_OUT, to see it cleared
    await srst(dut)
    await jtag.open_dm()
    await jtag.halt()
    assert await jtag.read_csr(DPC) < 0x400
    assert await jtag.sba_read(0x8000_4000) == 0
    assert await jtag.sba_read(0) == ROM0
    await jtag.resume()
    assert await expect(out, 3, "banner") == b"hi\n"


@cocotb.test()
async def progbuf_bank_switch(dut):
    """The store resets the hart in the middle of the abstract command, which then
    never ends. A store through the system bus (jtag_load) has no such problem."""
    jtag, _ = await start(dut)
    await jtag.open_dm()
    await jtag.halt()
    await jtag.sba_write(0x4000_0000, 0x0000_006F)                    # j .
    for reg, value in ((8, 0x7FFF_FFFC), (9, 1)):
        await jtag.dmi(DATA0, value, write=True)
        await jtag.abstract(0x0023_1000 | reg)
    await jtag.dmi(PROGBUF0, 0x0094_2023, write=True)                 # sw s1, 0(s0)
    await jtag.dmi(PROGBUF0 + 1, 0x0010_0073, write=True)             # ebreak
    await jtag.dmi(COMMAND, 0x0004_0000, write=True)                  # postexec
    await Timer(1, "ms")
    busy = 1 << 12
    assert await jtag.dmi(ABSTRACTCS) & busy, "not stuck: update docs/system/known-issues.md"
    assert await jtag.sba_read(0x7FFF_FFFC) & 1 == 1, "the store did not land"
    await jtag.dmi(DMCONTROL, 0, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    assert not await jtag.dmi(ABSTRACTCS) & busy
    await jtag.halt()
    assert await jtag.read_csr(DPC) == 0, "hart not spinning at 0 in RAM"
