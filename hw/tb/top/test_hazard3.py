"""Hazard3 trial: boot through the ROM bootloader, then debug over JTAG."""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

CLK_NS = 100                 # 10 MHz
BIT_NS = 1600                # 625000 baud, as build_bootloader.sh is given
RAM = 0x4000_0000            # RAM before the bank switch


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
    """Wait up to 5 ms of simulated time for n bytes and take them."""
    for _ in range(5_000_000 // BIT_NS):
        if len(out) >= n:
            got = bytes(out[:n])
            del out[:n]
            return got
        await Timer(BIT_NS, unit="ns")
    raise AssertionError(f"timeout waiting for {what}: got {bytes(out)!r}")


def be(x):
    return x.to_bytes(4, "big")


class Jtag:
    def __init__(self, dut):
        self.dut = dut

    async def clock(self, tms, tdi=0):
        self.dut.jtag_tms.value = tms
        self.dut.jtag_tdi.value = tdi
        await Timer(500, unit="ns")
        tdo = int(self.dut.jtag_tdo.value)
        self.dut.jtag_tck.value = 1
        await Timer(500, unit="ns")
        self.dut.jtag_tck.value = 0
        return tdo

    async def reset(self):
        for _ in range(6):
            await self.clock(1)
        await self.clock(0)

    async def scan(self, bits, value, ir=False):
        """From Run-Test/Idle, shift IR or DR and return to idle."""
        for tms in ([1, 1, 0, 0] if ir else [1, 0, 0]):
            await self.clock(tms)
        out = 0
        for i in range(bits):
            out |= await self.clock(1 if i == bits - 1 else 0, (value >> i) & 1) << i
        await self.clock(1)
        await self.clock(0)
        return out

    async def dmi(self, addr, data=0, write=False):
        """One DMI access. W_PADDR = 9, so 7 address bits."""
        await self.scan(41, (addr << 34) | (data << 2) | (2 if write else 1))
        for _ in range(20):
            await self.clock(0)
        out = await self.scan(41, 0)
        assert out & 3 == 0, f"DMI error {out & 3} at {addr:#x}"
        return (out >> 2) & 0xFFFF_FFFF

    async def wait_status(self, bit):
        for _ in range(20):
            if (await self.dmi(0x11) >> bit) & 1:
                return
        raise AssertionError(f"dmstatus bit {bit} never set")


@cocotb.test()
async def hazard3_boot_and_debug(dut):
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

    await jtag.reset()
    idcode = await jtag.scan(32, 0)          # IDCODE is selected after reset
    assert idcode == 0x67, f"IDCODE {idcode:#x}"
    await jtag.scan(5, 0x11, ir=True)        # DMI

    await jtag.dmi(0x10, 0x0000_0001, write=True)       # dmactive
    await jtag.dmi(0x10, 0x8000_0001, write=True)       # haltreq
    await jtag.wait_status(9)                           # allhalted
    await jtag.dmi(0x10, 0x0000_0001, write=True)
    dut._log.info("halted over JTAG")

    await jtag.dmi(0x17, 0x0022_100D, write=True)       # x13 (a3) into data0
    a3 = await jtag.dmi(0x04)
    assert a3 == 0x5A5A_1234, f"a3 = {a3:#x}"

    await jtag.dmi(0x38, 0x0014_0000, write=True)       # sbcs: 32-bit, read on address
    await jtag.dmi(0x39, 0x0000_1FFC, write=True)       # sbaddress0
    word = await jtag.dmi(0x3C)
    assert word == 0x5A5A_1234, f"system bus read = {word:#x}"
    dut._log.info("register and memory read over JTAG")

    await jtag.dmi(0x10, 0x4000_0001, write=True)       # resumereq
    await jtag.wait_status(17)                          # allresumeack
    dut._log.info("resumed")
