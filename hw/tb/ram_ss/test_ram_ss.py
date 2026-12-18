"""Directed tests of ram_ss, the 8 KiB RAM (two banks of four byte-lane
1024 x 8 macros), on the generic macro model.

The port is what cpu_ss drives: one access per cycle, ram_read or ram_write,
never both (V-RAM-CHK-003 is the formal check of that). A read returns its
word on ram_rdata from the next cycle.
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge

from hw.tb.tb_utils.coverage import Cross


class Port:
    def __init__(self, dut):
        self.dut = dut

    async def idle(self, addr=0):
        d = self.dut
        d.ram_read.value = 0
        d.ram_write.value = 0
        d.ram_addr.value = addr
        await RisingEdge(d.clk)

    async def write(self, addr, data, strb=0xF):
        d = self.dut
        d.ram_addr.value = addr
        d.ram_read.value = 0
        d.ram_write.value = 1
        d.ram_wdata.value = data
        d.ram_wstrb.value = strb
        await RisingEdge(d.clk)
        d.ram_write.value = 0

    async def read(self, addr):
        d = self.dut
        d.ram_addr.value = addr
        d.ram_read.value = 1
        d.ram_write.value = 0
        await RisingEdge(d.clk)
        d.ram_read.value = 0
        await FallingEdge(d.clk)
        return int(d.ram_rdata.value)


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.ram_read.value = 0
    dut.ram_write.value = 0
    dut.ram_addr.value = 0
    dut.ram_wdata.value = 0
    dut.ram_wstrb.value = 0
    await ClockCycles(dut.clk, 3)
    return Port(dut)


def lanes(strb):
    return sum(0xFF << (8 * i) for i in range(4) if (strb >> i) & 1)


@cocotb.test()
async def test_partial_stores_lane_isolation(dut):
    """V-RAM-CHK-004: byte and halfword stores at every offset, in both banks,
    change only their own lanes; the same address in the other bank is
    untouched."""
    port = await setup(dut)
    rng = random.Random(4)
    cross = Cross("ram_ss partial store", bank=(0, 1), size=("byte", "half"), offset=range(4),
                  legal=lambda bank, size, offset: size == "byte" or offset % 2 == 0)
    stores = [("byte", o, 1 << o) for o in range(4)] + [("half", 0, 0x3), ("half", 2, 0xC)]
    for bank in (0, 1):
        for size, off, strb in stores:
            word = rng.randrange(1024)
            addr = (bank << 10) | word
            other = ((1 - bank) << 10) | word
            base, base_o, new = 0x11223344, 0x55667788, rng.getrandbits(32)
            await port.write(addr, base)
            await port.write(other, base_o)
            await port.write(addr, new, strb)
            exp = (base & ~lanes(strb)) | (new & lanes(strb))
            got = await port.read(addr)
            assert got == exp, (f"bank {bank}, {size} at +{off}: read {got:#010x}, "
                                f"expected {exp:#010x}")
            got_o = await port.read(other)
            assert got_o == base_o, (f"bank {bank}, {size} at +{off}: the other bank's word "
                                     f"changed to {got_o:#010x}")
            cross.sample(bank=bank, size=size, offset=off)
    cross.check()


@cocotb.test()
async def test_read_data_holds(dut):
    """V-RAM-CHK-005 (GRPR-RAM-004): ram_rdata holds the last read word until
    the next read: through idle cycles with the address moving, through
    writes to the other bank, and through writes to the same bank."""
    port = await setup(dut)
    rng = random.Random(5)
    mem = {}
    for addr in range(2048):
        mem[addr] = (addr * 0x9E3779B1) & 0xFFFFFFFF
        await port.write(addr, mem[addr])
    cases = Cross("ram_ss read hold", read_bank=(0, 1),
                  between=("idle", "write_other_bank", "write_same_bank"))
    for trial in range(60):
        bank = trial % 2
        addr = (bank << 10) | rng.randrange(1024)
        exp = await port.read(addr)
        assert exp == mem[addr], f"read {addr:#x}: {exp:#010x}, expected {mem[addr]:#010x}"
        between = ("idle", "write_other_bank", "write_same_bank")[(trial // 2) % 3]
        for _ in range(rng.randint(1, 6)):
            if between == "idle":
                await port.idle(rng.randrange(2048))
            else:
                wb = (1 - bank) if between == "write_other_bank" else bank
                waddr = (wb << 10) | rng.randrange(1024)
                if waddr == addr:
                    continue
                data, strb = rng.getrandbits(32), rng.randrange(1, 16)
                await port.write(waddr, data, strb)
                mem[waddr] = (mem[waddr] & ~lanes(strb)) | (data & lanes(strb))
            await FallingEdge(dut.clk)
            got = int(dut.ram_rdata.value)
            assert got == exp, (f"after a read of {addr:#x} ({exp:#010x}), {between}: "
                                f"ram_rdata changed to {got:#010x}")
        cases.sample(read_bank=bank, between=between)
    cases.check()
