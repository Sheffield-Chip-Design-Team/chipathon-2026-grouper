"""Hazard3 debug over JTAG on the gate-level netlist (run_chip_core_gl.py --jtag).

test_hazard3.py's checks without its UART program load, which at the netlist
ROM's 19200 baud would cost ~130 ms of simulated time per test. Each test resets
the chip, waits for the bootloader's "hi", and works on the running ROM:

gl_debug_halt_sba     IDCODE; halt; dpc (program buffer) and sp (abstract
                      command); system-bus write and read in both RAM banks and
                      GPIO_OUT, seen on the pads, with the RAM restored; resume,
                      then halt again: still in the ROM with the same sp
gl_debug_resets       hart reset with halt-on-reset stops at 0x0 and keeps
                      GPIO_OUT; ndmreset restarts the ROM ("hi" again)
gl_dmihardreset       a busy DMI at TCK = f_clk is recovered through dtmcs;
                      the hart keeps running
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer

from hw.tb.top.test_hazard3 import (
    ACKHAVERESET, ALLHALTED, ALLHAVERESET, ALLRESUMEACK, ALLRUNNING, CLK_NS,
    CLRRESETHALTREQ, DMACTIVE, DPC, DMCONTROL, GPIO_OUT, HARTRESET,
    IR_DMI, IR_DTMCS, NDMRESET, RAM, RESUMEREQ, SETRESETHALTREQ, Jtag, expect,
    uart_listen)


async def boot_rom(dut):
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
    dut._log.info("bootloader is up")
    return jtag, out


@cocotb.test()
async def gl_debug_halt_sba(dut):
    jtag, out = await boot_rom(dut)
    await jtag.reset()
    idcode = await jtag.scan(32, 0)
    assert idcode == 0x67, f"IDCODE {idcode:#x}"
    await jtag.scan(5, IR_DMI, ir=True)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE | (1 << 31), write=True)       # haltreq
    await jtag.wait_status(ALLHALTED)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    dpc = await jtag.read_csr(DPC)
    assert dpc < 0x400, f"halted at {dpc:#x}, not in the ROM"
    sp = await jtag.read_gpr(2)
    dut._log.info("halted at %#x, sp %#x", dpc, sp)
    assert RAM <= sp <= RAM + 0x2000, f"sp {sp:#x} outside RAM"
    # RAM + 0x1FF0 is the bootloader's own stack frame (sp above): put back what
    # was there, so the resume below runs the bootloader it interrupted.
    for addr, val in ((RAM + 0x10, 0x1234_5678), (RAM + 0x1FF0, 0x9ABC_DEF0),
                      (GPIO_OUT, 0x000A_5A5A)):
        old = await jtag.sba_read(addr)
        await jtag.sba_write(addr, val)
        got = await jtag.sba_read(addr)
        assert got == val, f"system bus {addr:#x}: wrote {val:#x}, read {got:#x}"
        if addr == GPIO_OUT:
            assert int(dut.gpio_out.value) & 0xFFFFF == val, "GPIO_OUT not on the pads"
        await jtag.sba_write(addr, old)
        assert await jtag.sba_read(addr) == old, f"system bus {addr:#x}: restore failed"
    dut._log.info("system-bus writes and reads: both RAM banks and GPIO_OUT (seen on the pads)")
    await jtag.dmi(DMCONTROL, DMACTIVE | RESUMEREQ, write=True)
    await jtag.wait_status(ALLRESUMEACK)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    assert await jtag.status(ALLRUNNING), "not running after resume"
    # allrunning alone would hold for a bootloader that crashed into a trap
    # loop: let it run, halt again and check it is still waiting in the ROM.
    await Timer(100, unit="us")
    await jtag.dmi(DMCONTROL, DMACTIVE | (1 << 31), write=True)       # haltreq
    await jtag.wait_status(ALLHALTED)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    dpc2, sp2 = await jtag.read_csr(DPC), await jtag.read_gpr(2)
    assert dpc2 < 0x400 and sp2 == sp, f"after resume: dpc {dpc2:#x}, sp {sp2:#x} (was {sp:#x})"
    await jtag.dmi(DMCONTROL, DMACTIVE | RESUMEREQ, write=True)
    await jtag.wait_status(ALLRESUMEACK)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    assert not out, f"unexpected UART output: {bytes(out)!r}"
    dut._log.info("resumed; halted again at %#x with sp unchanged, so the bootloader survived", dpc2)


@cocotb.test()
async def gl_debug_resets(dut):
    jtag, out = await boot_rom(dut)
    await jtag.open_dm()
    gpio = 0x000C_3C3C
    await jtag.sba_write(GPIO_OUT, gpio)
    await jtag.dmi(DMCONTROL, DMACTIVE | SETRESETHALTREQ, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE | HARTRESET, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    await jtag.wait_status(ALLHAVERESET)
    await jtag.wait_status(ALLHALTED)
    dpc = await jtag.read_csr(DPC)
    assert dpc == 0, f"halted after hart reset at {dpc:#x}"
    assert await jtag.sba_read(GPIO_OUT) == gpio, "GPIO_OUT lost on hart reset"
    dut._log.info("hart reset: halted at 0x0, GPIO_OUT kept")
    await jtag.dmi(DMCONTROL, DMACTIVE | ACKHAVERESET | CLRRESETHALTREQ, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE | RESUMEREQ, write=True)
    await jtag.wait_status(ALLRESUMEACK)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    assert await expect(out, 3, "banner after hart reset") == b"hi\n"
    await jtag.dmi(DMCONTROL, DMACTIVE | NDMRESET, write=True)
    await jtag.dmi(DMCONTROL, DMACTIVE, write=True)
    assert await expect(out, 3, "banner after ndmreset") == b"hi\n"
    assert await jtag.sba_read(GPIO_OUT) == gpio, "GPIO_OUT lost on ndmreset"
    dut._log.info("ndmreset: ROM restarted, GPIO_OUT kept")


@cocotb.test()
async def gl_dmihardreset(dut):
    jtag, out = await boot_rom(dut)
    await jtag.open_dm()
    jtag.half_ns = 50                                                  # TCK = f_clk
    from hw.tb.top.test_hazard3 import DMSTATUS
    await jtag.scan(41, (DMSTATUS << 34) | 1)
    first = await jtag.scan(41, 0)
    assert first & 3 == 3, f"DMI op status {first & 3}, expected busy (3)"
    jtag.half_ns = 500
    await jtag.scan(5, IR_DTMCS, ir=True)
    await jtag.scan(32, (1 << 17) | (1 << 16))
    dtmcs = await jtag.scan(32, 0)
    assert (dtmcs >> 10) & 3 == 0, f"dmistat {(dtmcs >> 10) & 3} after dmihardreset"
    await jtag.scan(5, IR_DMI, ir=True)
    assert await jtag.status(ALLRUNNING), "hart not running"
    assert not await jtag.status(ALLHAVERESET), "the hart was reset"
    await Timer(200, unit="us")
    assert not out, f"UART output, so the ROM restarted: {bytes(out)!r}"
    dut._log.info("dmihardreset cleared a busy DMI; the hart kept running")
