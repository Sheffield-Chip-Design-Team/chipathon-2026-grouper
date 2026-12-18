"""Directed tests for ahb_spi_s_regs: the shared-register SPI slave.

    fusesoc run --no-export sharc:comms_ip:ahb_spi_s_regs_directed

The host model drives the pads through a 2-cycle delay, like the synchronisers
in grouper_soc_top, and samples MISO on its own rising SCK. SCK runs at the
specified limit, HCLK/10, unless a test says otherwise. Each line can be given
one more cycle of delay (`skew`), as separate synchronisers may resolve a change
a cycle apart, and every MISO sample checks that the slave is driving it.

Host timing (GRPR-SPIS-104), in HCLK cycles at the pads: `lead` from SS falling
to the first SCK rise (>= 4), `lag` from the last SCK rise to SS rising (>= 2;
mode 0 makes it at least half an SCK period), `idle` with SS high between
transactions (>= 2).
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge

from hw.tb.tb_utils.ahb_utils import HSIZE_BYTE, HSIZE_HALF, HSIZE_WORD, ahb_read, ahb_write

CTRL, STATUS, IRQ_EN, INBOX, OUTBOX = 0x00, 0x04, 0x08, 0x0C, 0x10
HOST_WROTE, HOST_READ, DOORBELL, OVERWRITTEN, REPLY_READY, BUSY = (1 << i for i in range(6))
H_STATUS, H_DOORBELL, H_INBOX, H_OUTBOX = 0x0, 0x1, 0x4, 0x8
WRITE = 0x80


class Host:
    """SPI mode 0 master. `half` is half an SCK period in HCLK cycles."""

    def __init__(self, dut, half=5):
        self.dut, self.half = dut, half
        self.lead, self.lag_extra, self.idle = None, 0, 8   # lead None: 2 * half
        self.skew = {"ss": 0, "sck": 0, "mosi": 0}           # 0 or 1 more cycle
        self.ss, self.sck, self.mosi = 1, 0, 0
        self._first = 0
        self.undriven = 0       # MISO samples taken while the slave was not driving
        self.check_driven = True
        cocotb.start_soon(self._sync())

    async def _sync(self):
        hist = [(self.ss, self.sck, self.mosi)] * 3
        while True:
            await RisingEdge(self.dut.HCLK)
            hist = hist[1:] + [(self.ss, self.sck, self.mosi)]
            for i, name in enumerate(("ss", "sck", "mosi")):
                getattr(self.dut, f"spi_s_{name}_i").value = hist[1 - self.skew[name]][i]

    async def wait(self, n):
        await ClockCycles(self.dut.HCLK, n)

    async def begin(self):
        self.ss = 0
        self._first = 2 * self.half if self.lead is None else self.lead

    async def end(self):
        self.ss = 1
        await self.wait(self.idle)

    async def bits(self, value, n=8):
        got = 0
        for i in range(n):
            self.mosi = (value >> (7 - i)) & 1
            await self.wait(self._first or self.half)    # the lead, before the first rise
            self._first = 0
            if not int(self.dut.spi_s_miso_oe.value):
                self.undriven += 1
            got = got << 1 | int(self.dut.spi_s_miso_o.value)
            self.sck = 1
            await self.wait(self.half)
            self.sck = 0
        return got

    async def xfer(self, *data):
        await self.begin()
        got = [await self.bits(b) for b in data]
        await self.wait(self.lag_extra)
        await self.end()
        if self.check_driven:
            assert self.undriven == 0, f"host sampled an undriven MISO {self.undriven} times"
        return got

    async def write(self, addr, *data):
        return (await self.xfer(WRITE | addr, *data))[0]

    async def read(self, addr, n=1):
        got = await self.xfer(addr, *[0xFF] * n)
        return got[0], got[1:]


async def rd(dut, addr, size=HSIZE_WORD):
    data, hresp = await ahb_read(dut, addr, size)
    assert hresp == 0, f"read {addr:#x} errored"
    return data


async def wr(dut, addr, data, size=HSIZE_WORD):
    assert await ahb_write(dut, addr, data, size) == 0, f"write {addr:#x} errored"


async def start(dut, enable=True, half=5):
    cocotb.start_soon(Clock(dut.HCLK, 100, "ns").start())
    for s in ("HADDR", "HBURST", "HMASTLOCK", "HPROT", "HTRANS", "HWDATA", "HWRITE", "HSEL",
              "spi_s_ss_i", "spi_s_sck_i", "spi_s_mosi_i"):
        getattr(dut, s).value = 0
    dut.HSIZE.value = HSIZE_WORD
    dut.HREADYIN.value = 1
    dut.HRESETn.value = 0
    host = Host(dut, half)
    await ClockCycles(dut.HCLK, 5)
    dut.HRESETn.value = 1
    await ClockCycles(dut.HCLK, 3)
    if enable:
        await wr(dut, CTRL, 1)
        await ClockCycles(dut.HCLK, 3)
    return host


@cocotb.test()
async def test_reset_state(dut):
    """Everything off: disabled, no enables, no flags, no interrupt, MISO released."""
    await start(dut, enable=False)
    for a in (CTRL, STATUS, IRQ_EN, OUTBOX):
        assert await rd(dut, a) == 0
    assert (int(dut.irq.value), int(dut.spi_s_attn_o.value), int(dut.spi_s_miso_oe.value)) == (0, 0, 0)


@cocotb.test()
async def test_host_to_cpu(dut):
    """A whole word, byte 0 first; HOST_WROTE only once SS has risen."""
    host = await start(dut)
    await host.begin()
    for b in (WRITE | H_INBOX, 0x11, 0x22, 0x33, 0x44):
        await host.bits(b)
    await host.wait(5)
    assert await rd(dut, STATUS) == BUSY
    await host.end()
    assert await rd(dut, STATUS) == HOST_WROTE
    assert await rd(dut, INBOX) == 0x44332211
    # One byte in the middle, the others stay
    await wr(dut, STATUS, HOST_WROTE)
    await host.write(H_INBOX + 2, 0xAB)
    assert await rd(dut, INBOX) == 0x44AB2211


@cocotb.test()
async def test_cpu_to_host(dut):
    """A reply: ATTN up, the host reads it, ATTN down, HOST_READ."""
    host = await start(dut)
    await wr(dut, OUTBOX, 0xDEADBEEF)
    assert await rd(dut, STATUS) == REPLY_READY
    assert int(dut.spi_s_attn_o.value) == 1
    status, data = await host.read(H_OUTBOX, 4)
    assert status == 0xA1, hex(status)
    assert data == [0xEF, 0xBE, 0xAD, 0xDE]
    assert int(dut.spi_s_attn_o.value) == 0
    assert await rd(dut, STATUS) == HOST_READ


@cocotb.test()
async def test_mailbox_word_contract(dut):
    """GRPR-SPIS-113: the boxes are not reset, so whatever they power up holding,
    a whole-word message each way arrives exactly; after that a short one changes
    only its own bytes."""
    rng = random.Random(113)
    host = await start(dut)
    for _ in range(3):
        # Power-up contents: anything
        junk = rng.getrandbits(32)
        dut.inbox.value = junk
        dut.outbox.value = rng.getrandbits(32)
        await ClockCycles(dut.HCLK, 2)
        assert await rd(dut, INBOX) == junk, "the power-up contents did not reach the box"
        word, reply = rng.getrandbits(32), rng.getrandbits(32)
        await host.write(H_INBOX, *word.to_bytes(4, "little"))
        assert await rd(dut, INBOX) == word
        await wr(dut, STATUS, HOST_WROTE)
        await wr(dut, OUTBOX, reply)
        assert (await host.read(H_OUTBOX, 4))[1] == list(reply.to_bytes(4, "little"))
        await wr(dut, STATUS, HOST_READ)
        # Short messages: the other bytes are the previous message's
        await host.write(H_INBOX + 1, 0x5A)
        assert await rd(dut, INBOX) == (word & ~0xFF00) | 0x5A00
        await wr(dut, STATUS, HOST_WROTE)
        await wr(dut, OUTBOX, 0xC3, HSIZE_BYTE)
        assert (await host.read(H_OUTBOX, 4))[1] == [0xC3] + list(reply.to_bytes(4, "little"))[1:]
        await wr(dut, STATUS, HOST_READ)


@cocotb.test()
async def test_reply_ready_follows_byte_0(dut):
    """Byte stores build a reply; only the one covering byte 0 makes it ready."""
    host = await start(dut)
    for lane in (3, 2, 1):
        await wr(dut, OUTBOX + lane, (0x50 + lane) << (8 * lane), HSIZE_BYTE)
        assert await rd(dut, STATUS) == 0
    await wr(dut, OUTBOX, 0x50, HSIZE_BYTE)
    assert await rd(dut, STATUS) == REPLY_READY
    assert (await host.read(H_OUTBOX, 4))[1] == [0x50, 0x51, 0x52, 0x53]
    await wr(dut, OUTBOX + 2, 0x7766_0000, HSIZE_HALF)
    assert await rd(dut, STATUS) & REPLY_READY == 0


@cocotb.test()
async def test_host_address_map(dut):
    """Every address, both directions: only INBOX and DOORBELL take writes, only
    STATUS and OUTBOX return data, and the address stops at 0xF."""
    host = await start(dut)
    await wr(dut, OUTBOX, 0x04030201)
    _, data = await host.read(0x0, 20)
    assert data == [0xA1, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4] + [0] * 8, data
    await wr(dut, OUTBOX, 0x04030201)
    await host.write(0x0, *[0x80 + 2 * i for i in range(20)])      # bit 0 clear: no doorbell
    assert await rd(dut, INBOX) == 0x8E8C8A88
    assert await rd(dut, STATUS) == HOST_WROTE | HOST_READ | REPLY_READY
    assert (await host.read(H_OUTBOX, 4))[1] == [1, 2, 3, 4]


@cocotb.test()
async def test_doorbell(dut):
    """Rings at the byte, not at SS; bit 0 only."""
    host = await start(dut)
    await host.write(H_DOORBELL, 0xFE)
    assert await rd(dut, STATUS) == 0
    await host.begin()
    await host.bits(WRITE | H_DOORBELL)
    await host.bits(0x01)
    await host.wait(3)
    assert await rd(dut, STATUS) == DOORBELL | BUSY
    await host.end()
    assert (await host.read(H_STATUS))[0] == 0xA4


@cocotb.test()
async def test_overwritten(dut):
    """Writing before the CPU has cleared HOST_WROTE is flagged; the data lands."""
    host = await start(dut)
    await host.write(H_INBOX, 1, 2, 3, 4)
    assert await host.write(H_INBOX, 9) == 0xA2
    assert await rd(dut, STATUS) == HOST_WROTE | OVERWRITTEN
    assert await rd(dut, INBOX) == 0x04030209
    await wr(dut, STATUS, 0xF)
    await host.write(H_INBOX, 5)
    assert await rd(dut, STATUS) == HOST_WROTE


@cocotb.test()
async def test_irq_enables(dut):
    """Off at reset; each flag interrupts through its own enable only; W1C clears."""
    host = await start(dut)
    await host.write(H_INBOX, 1)
    await host.write(H_INBOX, 1)
    await host.write(H_DOORBELL, 1)
    await wr(dut, OUTBOX, 0)
    await host.read(H_OUTBOX, 1)
    assert await rd(dut, STATUS) == 0xF
    assert int(dut.irq.value) == 0
    for e in range(4):
        await wr(dut, IRQ_EN, 1 << e)
        await wr(dut, STATUS, 0xF & ~(1 << e))
        assert await rd(dut, STATUS) == 1 << e
        assert int(dut.irq.value) == 1
        for other in range(16):
            await wr(dut, IRQ_EN, other)
            await ClockCycles(dut.HCLK, 1)
            await FallingEdge(dut.HCLK)
            assert int(dut.irq.value) == (other >> e) & 1
            assert await rd(dut, IRQ_EN) == other
        await wr(dut, IRQ_EN, 0)
        await host.write(H_INBOX, 1)                               # set all four again
        await host.write(H_INBOX, 1)
        await host.write(H_DOORBELL, 1)
        await wr(dut, OUTBOX, 0)
        await host.read(H_OUTBOX, 1)
        assert await rd(dut, STATUS) == 0xF


@cocotb.test()
async def test_abort_at_every_bit(dut):
    """SS rising after any number of bits: whole bytes count, the rest is dropped,
    and the next transaction starts clean."""
    host = await start(dut)
    for n in range(0, 33):
        await wr(dut, STATUS, 0xF)
        await host.write(H_INBOX, 0, 0, 0)
        await wr(dut, STATUS, 0xF)
        frame = [WRITE | H_INBOX, 0xFF, 0xFF, 0xFF]
        await host.begin()
        for i in range(4):
            k = min(8, max(0, n - 8 * i))
            if k:
                await host.bits(frame[i], k)
        await host.wait(5)
        await host.end()
        done = max(0, n // 8 - 1)
        assert await rd(dut, INBOX) & 0xFFFFFF == (1 << 8 * done) - 1, n
        assert await rd(dut, STATUS) == (HOST_WROTE if done else 0), n
        assert (await host.read(H_STATUS))[1][0] & 0xF0 == 0xA0


@cocotb.test()
async def test_partial_reply_read_keeps_ready(dut):
    """A read cut short inside the first byte does not use the reply up."""
    host = await start(dut)
    await wr(dut, OUTBOX, 0x55)
    await host.begin()
    await host.bits(H_OUTBOX)
    await host.bits(0, 7)
    await host.wait(5)
    await host.end()
    assert await rd(dut, STATUS) == REPLY_READY
    assert (await host.read(H_OUTBOX))[1] == [0x55]


@cocotb.test()
async def test_idle_until_ss_high(dut):
    """Pads in GPIO mode read 0, which looks like a selected slave: stay idle."""
    host = await start(dut, enable=False)
    host.ss = 0
    await host.wait(5)
    await wr(dut, CTRL, 1)
    for b in (WRITE | H_INBOX, 0x12, 0x34):
        await host.bits(b)
        assert int(dut.spi_s_miso_oe.value) == 0
    await host.end()
    assert await rd(dut, STATUS) == 0
    assert host.undriven == 24
    host.undriven = 0
    await host.write(H_INBOX, 0x77)
    assert await rd(dut, STATUS) == HOST_WROTE


@cocotb.test()
async def test_disabled(dut):
    """Disabled: no MISO, no flags, and disabling mid-transfer drops it."""
    host = await start(dut, enable=False)
    host.check_driven = False
    await host.write(H_INBOX, 1, 2)
    assert host.undriven == 24          # MISO never driven while disabled
    assert await rd(dut, STATUS) == 0
    await wr(dut, CTRL, 1)
    await host.wait(3)
    await host.begin()
    await host.bits(WRITE | H_INBOX)
    await host.bits(0x99)
    await wr(dut, CTRL, 0)
    await host.bits(0x99)
    await host.end()
    assert await rd(dut, STATUS) == 0


@cocotb.test()
async def test_event_beats_clear(dut):
    """A clear in the same cycle as the event loses, at every offset around it."""
    host = await start(dut)
    seen = set()
    for offset in range(12):
        await wr(dut, STATUS, 0xF)
        await host.begin()
        await host.bits(WRITE | H_INBOX)
        await host.bits(0x5A)
        await host.wait(5)
        host.ss = 1
        if offset:
            await host.wait(offset)
        await wr(dut, STATUS, 0xF)                                 # 2 cycles: address, data
        await host.wait(10)
        seen.add((offset, await rd(dut, STATUS)))
    flags = [s for _, s in sorted(seen)]
    # Early clears leave the flag set, late ones clear it, one clean switch over
    assert flags[0] == HOST_WROTE and flags[-1] == 0
    assert flags == sorted(flags, reverse=True), flags


@cocotb.test()
async def test_bus_errors(dut):
    """Two-cycle ERROR on a write to INBOX and on any access past OUTBOX."""
    await start(dut)
    assert await ahb_write(dut, INBOX, 1) == 1
    for a in (0x14, 0x18, 0x1C):
        assert await ahb_write(dut, a, 1) == 1
        assert (await ahb_read(dut, a))[1] == 1
    # The rest of the 4 KiB window errors too, rather than aliasing the registers:
    # 0x20 would be CTRL and 0x30 OUTBOX
    for a in (0x20, 0x24, 0x30, 0x7F0, 0xFE0, 0xFFC):
        assert await ahb_write(dut, a, 0) == 1, f"{a:#x}"
        rdata, hresp = await ahb_read(dut, a)
        assert hresp == 1 and rdata == 0, f"{a:#x}: {rdata:#x}"
    assert await rd(dut, STATUS) == 0, "a write to 0x30 must not post a reply"
    assert await rd(dut, CTRL) == 1
    # Writes that miss lane 0 change nothing in the byte-wide registers
    await wr(dut, CTRL + 1, 0, HSIZE_BYTE)
    await wr(dut, IRQ_EN + 1, 0xFFFFFFFF, HSIZE_BYTE)
    assert (await rd(dut, CTRL), await rd(dut, IRQ_EN)) == (1, 0)


@cocotb.test()
async def test_random_traffic(dut):
    """Messages both ways at random speeds, with firmware polling in between."""
    rng = random.Random(1)
    host = await start(dut)
    for _ in range(150):
        host.half = rng.randrange(5, 12)
        host.lead = rng.randrange(4, 2 * host.half + 1)
        host.lag_extra, host.idle = rng.randrange(4), rng.randrange(2, 9)
        host.skew = {k: rng.randrange(2) for k in host.skew}
        await host.wait(rng.randrange(6))
        msg = [rng.randrange(256) for _ in range(4)]
        await host.write(H_INBOX, *msg)
        assert await rd(dut, INBOX) == int.from_bytes(bytes(msg), "little")
        await wr(dut, STATUS, HOST_WROTE)
        reply = rng.getrandbits(32)
        await wr(dut, OUTBOX, reply)
        status, data = await host.read(H_OUTBOX, 4)
        assert status & 0xF3 == 0xA1
        assert data == list(reply.to_bytes(4, "little"))
        assert await rd(dut, STATUS) == HOST_READ
        await wr(dut, STATUS, HOST_READ)


@cocotb.test()
async def test_reply_posted_during_host_read(dut):
    """GRPR-SPIS-109: a host read consumes the reply its STATUS byte announced, never
    one the CPU posts after that bit has gone out. CPU write at every offset."""
    host = await start(dut)
    old = 0x11111111
    clks = 2 * host.half * (8 * 5 + 1) + 4          # SS low to SS high, and a little more
    outcomes = set()
    for k, offset in enumerate(range(0, clks)):
        new = 0x22000000 | k
        task = cocotb.start_soon(host.xfer(H_OUTBOX, 0xFF, 0xFF, 0xFF, 0xFF))
        await host.wait(offset)
        await wr(dut, OUTBOX, new)
        got = await task
        st = await rd(dut, STATUS)
        if got[0] & 0x01:             # host STATUS bit 0: REPLY_READY
            # Told a reply was ready: it is the new one, whole, and now consumed
            assert got[1:] == list(new.to_bytes(4, "little")), (offset, got)
            assert st & (REPLY_READY | HOST_READ) == HOST_READ, (offset, hex(st))
            outcomes.add("consumed")
        else:
            # Told none was: the new reply is still waiting for the host
            assert st & (REPLY_READY | HOST_READ) == REPLY_READY, (offset, hex(st))
            assert int(dut.spi_s_attn_o.value) == 1
            assert (await host.read(H_OUTBOX, 4))[1] == list(new.to_bytes(4, "little"))
            outcomes.add("kept")
        await wr(dut, STATUS, HOST_READ)
        assert await rd(dut, STATUS) & REPLY_READY == 0
    assert outcomes == {"consumed", "kept"}


@cocotb.test()
async def test_host_timing_limits(dut):
    """GRPR-SPIS-104: lead 4, lag half an SCK period, idle 2 HCLK, with each line's
    synchroniser a cycle early or late; and a lead of 3 is too short."""
    host = await start(dut)
    host.lead, host.lag_extra, host.idle = 4, 0, 2
    n = 0
    for ss in (0, 1):
        for sck in (0, 1):
            for mosi in (0, 1):
                host.skew = {"ss": ss, "sck": sck, "mosi": mosi}
                msg = [n, 0x5A ^ n, 0xA5, 0xFF - n]
                await host.write(H_INBOX, *msg)
                await host.write(H_INBOX, *msg)          # back to back, idle 2
                assert await rd(dut, INBOX) == int.from_bytes(bytes(msg), "little")
                assert await rd(dut, STATUS) == HOST_WROTE | OVERWRITTEN
                await wr(dut, STATUS, 0xF)
                await wr(dut, OUTBOX, ~n & 0xFFFFFFFF)
                status, data = await host.read(H_OUTBOX, 4)
                assert status & 0xF1 == 0xA1
                assert data == list((~n & 0xFFFFFFFF).to_bytes(4, "little"))
                assert await rd(dut, STATUS) == HOST_READ
                await wr(dut, STATUS, HOST_READ)
                n += 1
    # One cycle less lead and the first STATUS bit can be sampled before MISO is driven
    host.lead, host.skew, host.check_driven = 3, {"ss": 1, "sck": 0, "mosi": 0}, False
    host.undriven = 0
    await host.read(H_STATUS)
    assert host.undriven == 1
