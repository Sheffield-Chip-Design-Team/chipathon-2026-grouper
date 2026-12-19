"""Directed cocotb tests for ahb_spi_m.

Two groups:

  * register tests  -- reset values, field placement, W1C, error responses
  * transaction tests -- the four APS6404L commands of GRPR-SPIM-006, checked
    against the decoded MOSI byte stream and SCK cycle count

The transaction tests are the ones that matter: they are what would have
caught the defects listed in hw/rtl/spi_m/spi_m_bugs.md.
"""

import functools
import logging

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import (
    ClockCycles,
    FallingEdge,
    RisingEdge,
    SimTimeoutError,
    Timer,
    with_timeout,
)

from hw.tb.tb_utils.coverage import Cross
from hw.tb.tb_utils.ahb_utils import (
    HSIZE_BYTE,
    HSIZE_HALF,
    HSIZE_WORD,
    ahb_read,
    ahb_write,
)
from hw.tb.spi_m.spi_m_utils import (
    ADDR,
    CMD,
    CTRL,
    DATA,
    IRQ_EN,
    IRQ_STATUS,
    IRQ_CFG_ERR,
    ST_TX_FULL,
    fifo_depth,
    IRQ_OVERFLOW,
    IRQ_OVERRUN,
    IRQ_UNDERFLOW,
    IRQ_TXN_COMPLETE,
    IRQ_UNDERRUN,
    OP_FAST_READ,
    OP_FAST_WRITE,
    OP_SPI_READ,
    OP_SPI_WRITE,
    FAST_READ_DUMMY,
    ST_BUSY,
    ST_RX_EMPTY,
    ST_TX_EMPTY,
    STATUS,
    SpiMonitor,
    cmd_word,
    ctrl_word,
    wait_not_busy,
)

log = logging.getLogger("cocotb.spi_m_tb")

CLK_PERIOD_NS = 10
# A small divider keeps the tests fast: SCK = HCLK / (2 * (CLKDIV + 1)).
TEST_CLKDIV = 1

async def settle(dut):
    """Advance to a clock edge before letting the test end.

    A test that returns immediately after a Timer or a value read leaves the
    simulator mid-cycle, and Verilator's VPI teardown then walks a partially
    updated model - which comes back as a bare exit -11 (SIGSEGV) from
    ./Vtop after the regression summary has already printed every test as
    passing. Ending on a clock edge lets the cycle complete first. Same
    reasoning, and the same helper, as soc_test() in hw/tb/top/test_soc.py.
    """
    try:
        await with_timeout(RisingEdge(dut.HCLK), 10 * CLK_PERIOD_NS, "ns")
    except SimTimeoutError:
        log.debug("settle: no clock edge - ending without one")
    except Exception as exc:
        log.debug("settle: %s", exc)


def spi_m_test(**kwargs):
    """cocotb.test that always ends its test on a clock edge. See settle()."""
    def wrap(fn):
        @cocotb.test(**kwargs)
        @functools.wraps(fn)
        async def inner(dut):
            try:
                await fn(dut)
            finally:
                await settle(dut)

        return inner

    return wrap


async def reset_dut(dut):
    dut.HRESETn.value = 0
    dut.HSEL.value = 0
    dut.HREADYIN.value = 1
    dut.HTRANS.value = 0
    dut.HWRITE.value = 0
    dut.HADDR.value = 0
    dut.HWDATA.value = 0
    dut.HSIZE.value = 2
    dut.HBURST.value = 0
    dut.HMASTLOCK.value = 0
    dut.HPROT.value = 0
    dut.spi_m_miso_i.value = 0

    await Timer(20, unit="ns")
    dut.HRESETn.value = 1
    await RisingEdge(dut.HCLK)


async def init_test(dut):
    """Start the clock and release reset. Returns with the DUT idle."""
    cocotb.start_soon(Clock(dut.HCLK, CLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)


async def configure(dut, cpol=0, cpha=0, clk_div=TEST_CLKDIV):
    """Program CTRL and confirm it read back."""
    value = ctrl_word(cpol=cpol, cpha=cpha, clk_div=clk_div, enable=1)
    hresp = await ahb_write(dut, CTRL, value)
    assert hresp == 0, "CTRL write errored unexpectedly"
    readback, _ = await ahb_read(dut, CTRL)
    assert readback == value, \
        "CTRL readback 0x%08x != written 0x%08x" % (readback, value)


async def push_tx(dut, data_bytes):
    """Push bytes into the TX FIFO via DATA, one byte per store.

    HSIZE_BYTE, not the default word size: a DATA write pushes 1-4 bytes
    according to the transfer size (SPIM-ISSUE-017 and the DATA row of the
    specification's register map), so a 32-bit store of one byte strobes all
    four lanes and queues that byte followed by three zeros. Pushing three
    bytes that way put 0xDE 0x00 0x00 on the wire and swallowed the two
    following stores, because the second and third arrived while the first
    store's lanes were still draining.
    """
    for byte in data_bytes:
        hresp = await ahb_write(dut, DATA, byte, size=HSIZE_BYTE)
        assert hresp == 0, "DATA write errored"


def expect_bytes(actual, expected, what):
    assert actual == expected, \
        "%s mismatch:\n  expected %s\n  actual   %s" % (
            what,
            " ".join("0x%02X" % b for b in expected),
            " ".join("0x%02X" % b for b in actual),
        )


# ---------------------------------------------------------------------------
# Register tests
# ---------------------------------------------------------------------------

@spi_m_test()
async def test_reset_values(dut):
    """Every register reads its specified reset value. GRPR-SPIM-001."""
    await init_test(dut)

    # CTRL resets with CLKDIV = 1 (4 MHz from 16 MHz -- GRPR-SPIM-013).
    ctrl, _ = await ahb_read(dut, CTRL)
    assert ctrl == 0x0000_0100, "CTRL reset 0x%08x != 0x00000100" % ctrl

    cmd, _ = await ahb_read(dut, CMD)
    assert cmd == 0, "CMD reset 0x%08x != 0" % cmd

    # STATUS reset 0x0A: TX_EMPTY and RX_EMPTY set, not busy.
    status, _ = await ahb_read(dut, STATUS)
    assert status == 0x0000_000A, "STATUS reset 0x%08x != 0x0A" % status

    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq == 0, "IRQ_STATUS reset 0x%08x != 0" % irq

    irq_en, _ = await ahb_read(dut, IRQ_EN)
    assert irq_en == 0, "IRQ_EN reset 0x%08x != 0" % irq_en

    addr, _ = await ahb_read(dut, ADDR)
    assert addr == 0, "ADDR reset 0x%08x != 0" % addr

    log.info("reset values OK")


@spi_m_test()
async def test_ctrl_fields(dut):
    """CTRL field placement: CPHA[0] CPOL[1] ENABLE[3] CLKDIV[15:8] IE[17:16]."""
    await init_test(dut)

    value = ctrl_word(cpol=1, cpha=1, clk_div=0xA5, enable=1,
                      ie_complete=1, ie_err=1)
    await ahb_write(dut, CTRL, value)
    readback, _ = await ahb_read(dut, CTRL)

    assert readback == value, \
        "CTRL readback 0x%08x != 0x%08x" % (readback, value)
    assert (readback >> 8) & 0xFF == 0xA5, "CLKDIV not at bits [15:8]"
    assert readback & 0x1 == 1 and (readback >> 1) & 0x1 == 1, "CPHA/CPOL wrong"
    assert (readback >> 3) & 0x1 == 1, "ENABLE not at bit 3"


@spi_m_test()
async def test_cmd_fields(dut):
    """CMD field placement, and START always reads back 0 (self-clearing)."""
    await init_test(dut)
    await configure(dut)

    # Descriptor only: no START, so nothing launches.
    value = cmd_word(opcode=0x9A, cmd_en=1, addr_en=1, addr_bytes=2,
                     data_en=1, dir_read=1, dummy=8, data_len=4, start=0)
    await ahb_write(dut, CMD, value)
    readback, _ = await ahb_read(dut, CMD)

    assert readback == value, \
        "CMD readback 0x%08x != 0x%08x" % (readback, value)
    assert (readback >> 1) & 0xFF == 0x9A, "OPCODE not at bits [8:1]"
    assert readback & 0x1 == 0, "START must always read 0"


@spi_m_test()
async def test_start_self_clears(dut):
    """SPIM-ISSUE-005: START is a pulse, so a transfer must not repeat."""
    await init_test(dut)
    await configure(dut)

    monitor = SpiMonitor(dut).start()
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1,
                                       data_en=0, start=1))
    await wait_not_busy(dut, ahb_read)

    # Give the block plenty of time to (wrongly) relaunch.
    await Timer(2000, unit="ns")
    monitor.stop()

    start, _ = await ahb_read(dut, CMD)
    assert start & 0x1 == 0, "START read back set"
    assert monitor.cs_windows == 1, \
        "transfer ran %d times, expected 1 (START did not self-clear)" % \
        monitor.cs_windows


@spi_m_test()
async def test_addr_byte_strobes(dut):
    """SPIM-ISSUE-019: a sub-word ADDR write must not clobber all 32 bits."""
    await init_test(dut)

    await ahb_write(dut, ADDR, 0x1234_5678)
    value, _ = await ahb_read(dut, ADDR)
    assert value == 0x1234_5678, "ADDR word write failed: 0x%08x" % value

    # Byte write to the lowest byte only.
    await ahb_write(dut, ADDR, 0xAA, size=HSIZE_BYTE)
    value, _ = await ahb_read(dut, ADDR)
    assert value == 0x1234_56AA, \
        "byte write to ADDR clobbered upper bytes: 0x%08x" % value


@spi_m_test()
async def test_irq_status_w1c(dut):
    """IRQ_STATUS bits are write-1-to-clear."""
    await init_test(dut)
    await configure(dut)

    # Reading the empty RX FIFO is an AHB access error, so it sets UNDERFLOW
    # (bit 4), not the in-transfer UNDERRUN (bit 1) -- SPIM-SPEC-001.
    await ahb_read(dut, DATA)
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_UNDERFLOW, "UNDERFLOW not set after empty RX read"
    assert not (irq & IRQ_UNDERRUN), \
        "an AHB read of an empty RX FIFO must not set the in-transfer UNDERRUN"

    # Writing 0 to the bit leaves it alone.
    await ahb_write(dut, IRQ_STATUS, 0)
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_UNDERFLOW, "UNDERFLOW cleared by a write of 0"

    # Writing 1 clears it.
    await ahb_write(dut, IRQ_STATUS, IRQ_UNDERFLOW)
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert not (irq & IRQ_UNDERFLOW), "UNDERFLOW not cleared by W1C"


@spi_m_test()
async def test_tx_overrun(dut):
    """Writing a full TX FIFO is dropped and sets OVERFLOW."""
    await init_test(dut)
    await configure(dut)

    # FIFO_DEPTH pushes fill it; the next one overruns.
    depth = fifo_depth(dut)
    await push_tx(dut, [0x11 * (i + 1) for i in range(depth)])
    status, _ = await ahb_read(dut, STATUS)
    assert not (status & ST_TX_EMPTY), "TX FIFO still reads empty after %d pushes" % depth
    assert status & ST_TX_FULL, "TX FIFO not full after %d pushes" % depth

    # A push to a full TX FIFO is an AHB access error, so it sets OVERFLOW
    # (bit 5), not the in-transfer OVERRUN (bit 2) -- SPIM-SPEC-001.
    await push_tx(dut, [0x55])
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_OVERFLOW, "OVERFLOW not set on write to a full TX FIFO"
    assert not (irq & IRQ_OVERRUN), \
        "an AHB write to a full TX FIFO must not set the in-transfer OVERRUN"


@spi_m_test()
async def test_word_push_meets_full_fifo(dut):
    """#45: a word store that meets a full TX FIFO leaves nothing behind.

    The FIFO is filled, a transfer starts draining it, and a 32-bit DATA store
    lands at every HCLK offset until the FIFO has drained completely: so it
    meets the FIFO full, with 1, 2 and 3 slots free, empty, and at some offset
    full on its first cycle with a slot freeing on the next. Then the bus is parked on an IDLE transfer with HSEL still
    high, which is what cpu_ss presents between accesses. The old block got
    this wrong in two ways:

      * the store completed with OVERFLOW set, but its lanes stayed pending
        and were pushed once the FIFO drained, so bytes the firmware was told
        were lost still went out on the wire;
      * pushing them re-asserted the stall, holding HREADYOUT low against the
        IDLE transfer (AHB-Lite 3.2 requires a zero-wait OKAY).

    At every offset the word's bytes on the wire must be a prefix of
    AA BB CC DD: all four if OVERFLOW is clear, fewer if it is set. And the
    IDLE transfer must never be stalled.
    """
    cocotb.start_soon(Clock(dut.HCLK, CLK_PERIOD_NS, unit="ns").start())
    word = [0xAA, 0xBB, 0xCC, 0xDD]
    outcomes = {}
    fill = [0x11 * (i + 1) for i in range(fifo_depth(dut))]

    # One byte on the wire is 8 SCK periods of 2 * (TEST_CLKDIV + 1) HCLKs.
    byte_hclks = 8 * 2 * (TEST_CLKDIV + 1)
    # The opcode, then the four queued bytes, then a byte of margin.
    for offset in range(0, (1 + len(fill) + 1) * byte_hclks):
        await reset_dut(dut)
        await configure(dut)
        monitor = SpiMonitor(dut).start()

        await push_tx(dut, fill)
        await ahb_write(dut, CMD, cmd_word(
            opcode=OP_SPI_WRITE, cmd_en=1, data_en=1,
            data_len=len(fill) + len(word),
        ))
        for _ in range(offset):
            await RisingEdge(dut.HCLK)

        value = word[0] | (word[1] << 8) | (word[2] << 16) | (word[3] << 24)
        hresp = await ahb_write(dut, DATA, value, size=HSIZE_WORD)
        assert hresp == 0, "offset %d: word DATA store errored" % offset

        # Park on IDLE with HSEL high, as cpu_ss does, while the wire drains.
        await RisingEdge(dut.HCLK)
        dut.HADDR.value = STATUS
        dut.HSEL.value = 1
        dut.HTRANS.value = 0
        dut.HWRITE.value = 0
        idle_stalls = 0
        for _ in range(12 * byte_hclks):
            await FallingEdge(dut.HCLK)
            if int(dut.HREADYOUT.value) == 0:
                idle_stalls += 1
        await RisingEdge(dut.HCLK)
        dut.HSEL.value = 0

        irq, _ = await ahb_read(dut, IRQ_STATUS)
        monitor.stop()
        overflow = bool(irq & IRQ_OVERFLOW)
        sent = monitor.mosi_bytes[1 + len(fill):]
        outcomes[(overflow, len(sent))] = outcomes.get((overflow, len(sent)), 0) + 1

        assert idle_stalls == 0, \
            "offset %d: an IDLE transfer was stalled for %d cycles" % (offset, idle_stalls)
        expect_bytes(monitor.mosi_bytes[1:1 + len(fill)], fill,
                     "offset %d: the bytes queued before the store" % offset)
        expect_bytes(sent, word[:len(sent)],
                     "offset %d: the word store's bytes on the wire" % offset)
        if overflow:
            assert len(sent) < len(word), \
                "offset %d: OVERFLOW set, yet all %d bytes went out" % (offset, len(sent))
        else:
            assert len(sent) == len(word), \
                "offset %d: OVERFLOW clear, but only %d of 4 bytes went out" % (offset, len(sent))

    log.info("(overflow, word bytes sent) -> offsets: %s", outcomes)
    # The sweep has to have reached both sides of the boundary to mean much.
    # Below FIFO_DEPTH 4 a word never fits whole, so every offset drops lanes.
    assert any(o for o, _ in outcomes), "no offset met a full FIFO"
    if len(fill) >= len(word):
        assert any(not o for o, _ in outcomes), "every offset met a full FIFO"


@spi_m_test()
async def test_illegal_mode_error_response(dut):
    """GRPR-SPIM-016 / SPIM-ISSUE-014: CPOL != CPHA gives a 2-cycle ERROR."""
    await init_test(dut)

    # CPHA=1, CPOL=0 is neither mode 0 nor mode 3.
    hresp = await ahb_write(dut, CTRL, (1 << 0) | (0 << 1))
    assert hresp == 1, "illegal CPOL/CPHA pair did not produce HRESP"

    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_CFG_ERR, "CFG_ERR not set for an illegal mode"

    # The illegal write must not have taken effect.
    ctrl, _ = await ahb_read(dut, CTRL)
    assert ctrl & 0x3 == 0, "illegal mode was accepted into CTRL"


@spi_m_test()
async def test_ctrl_mode_check_is_registered(dut):
    """The CPOL/CPHA check on a CTRL lane-0 write sits behind one wait state.

    GRPR-SPIM-016's compare used to run on HWDATA combinationally in the data
    phase and drive HREADYOUT/HRESP, so the CPU's write data looped straight
    back into its own HREADY in one cycle (a critical path at max_ss). Now the
    first data-phase cycle of a lane-0 CTRL write holds HREADYOUT low and
    registers the compare; the response comes from the register:

      legal pair:   1 wait state, then OKAY, and the write lands;
      illegal pair: 1 wait state, then the 2-cycle ERROR, nothing lands.

    A CTRL write that does not touch lane 0 is checked to stay zero-wait.
    """
    await init_test(dut)

    cycles = []          # (HREADYOUT, HRESP) on each falling edge of a write

    async def sample():
        while True:
            await FallingEdge(dut.HCLK)
            cycles.append((int(dut.HREADYOUT.value), int(dut.HRESP.value)))

    async def write(addr, value, size=HSIZE_WORD):
        cycles.clear()
        mon = cocotb.start_soon(sample())
        hresp = await ahb_write(dut, addr, value, size=size)
        mon.kill()
        waits = sum(1 for r, e in cycles if r == 0 and e == 0)
        errs = sum(1 for _, e in cycles if e == 1)
        return hresp, waits, errs

    hresp, waits, errs = await write(CTRL, ctrl_word(cpol=1, cpha=1, clk_div=0x21, enable=1))
    assert hresp == 0 and errs == 0, "legal CTRL write errored"
    assert waits == 1, "legal lane-0 CTRL write took %d wait states, expected 1" % waits
    before, _ = await ahb_read(dut, CTRL)
    assert before & 0x3 == 0x3 and (before >> 8) & 0xFF == 0x21, "legal CTRL write did not land"

    hresp, waits, errs = await write(CTRL, ctrl_word(cpol=0, cpha=1, clk_div=0x77, enable=1))
    assert hresp == 1, "illegal CPOL/CPHA pair did not produce HRESP"
    assert waits == 1, "illegal lane-0 CTRL write took %d plain wait states, expected 1" % waits
    assert errs == 2, "ERROR response lasted %d cycles, expected 2" % errs
    after, _ = await ahb_read(dut, CTRL)
    assert after == before, "illegal CTRL write changed CTRL (%#x -> %#x)" % (before, after)

    # CLKDIV only (lane 1): no mode check, no wait state.
    hresp, waits, errs = await write(CTRL + 1, 0x09 << 8, size=HSIZE_BYTE)   # lane 1 data on HWDATA[15:8]
    assert hresp == 0 and errs == 0, "CLKDIV byte write errored"
    assert waits == 0, "lane-1 CTRL write took %d wait states, expected none" % waits
    clk, _ = await ahb_read(dut, CTRL)
    assert (clk >> 8) & 0xFF == 0x09, "CLKDIV byte write did not land"


async def ahb_pipeline(dut, xfers):
    """Pipelined AHB-Lite master: each address phase is issued in the cycle the
    previous transfer completes, with no idle cycle between them, including in
    the second cycle of an ERROR response (the master keeps its next transfer).

    xfers: list of (write, addr, data, size). Returns, per transfer,
    (hresp, plain_waits, error_cycles, rdata).
    """
    n = len(xfers)

    def drive_ap(i):
        if i < n:
            write, addr, _, size = xfers[i]
            dut.HADDR.value = addr
            dut.HSIZE.value = size
            dut.HWRITE.value = write
            dut.HTRANS.value = 0b10          # NONSEQ
            dut.HSEL.value = 1
        else:
            dut.HTRANS.value = 0b00          # IDLE
            dut.HSEL.value = 0
            dut.HWRITE.value = 0

    results = []
    await RisingEdge(dut.HCLK)
    drive_ap(0)
    dut.HREADYIN.value = 1
    ap, dp, cycles, rdata = 0, None, [], None
    while True:
        await FallingEdge(dut.HCLK)
        ready = int(dut.HREADYOUT.value) if dp is not None else 1
        resp = int(dut.HRESP.value) if dp is not None else 0
        dut.HREADYIN.value = ready
        if dp is not None:
            cycles.append((ready, resp))
            if ready:
                rdata = int(dut.HRDATA.value)
        await RisingEdge(dut.HCLK)
        if not ready:
            continue
        if dp is not None:
            results.append((int(any(e for _, e in cycles)),
                            sum(1 for r, e in cycles if r == 0 and e == 0),
                            sum(e for _, e in cycles), rdata))
        if ap >= n:
            break
        dp, ap, cycles, rdata = ap, ap + 1, [], None
        drive_ap(ap)
        if xfers[dp][0]:
            dut.HWDATA.value = xfers[dp][2]
    dut.HREADYIN.value = 1
    return results


@spi_m_test()
async def test_ctrl_writes_back_to_back(dut):
    """Lane-0 CTRL writes and the transfers right behind them, with no idle cycles.

    The registered CPOL/CPHA check (GRPR-SPIM-016) holds the pipeline register
    for one wait state. Back to back, the second write's address phase is taken
    in the cycle the first completes, so it must still get its own wait state
    and land; a transfer issued in an ERROR's second cycle must complete
    normally; and a read straight after a write must see it.
    """
    await init_test(dut)
    W, R = 1, 0
    a = ctrl_word(cpol=0, cpha=0, clk_div=0x21, enable=1)
    b = ctrl_word(cpol=1, cpha=1, clk_div=0x33, enable=1)
    bad = ctrl_word(cpol=1, cpha=0, clk_div=0x77, enable=0)

    res = await ahb_pipeline(dut, [
        (W, CTRL, a, HSIZE_WORD),
        (R, CTRL, 0, HSIZE_WORD),               # the first write landed
        (W, CTRL, b, HSIZE_WORD),
        (R, CTRL, 0, HSIZE_WORD),
        (W, CTRL, bad, HSIZE_WORD),
        (W, CTRL + 1, 0x09 << 8, HSIZE_BYTE),   # issued in the ERROR's second cycle
        (R, CTRL, 0, HSIZE_WORD),
    ])
    (r_a, r_rd0, r_b, r_rd1, r_bad, r_div, r_rd2) = res

    assert r_a[:3] == (0, 1, 0), "first CTRL write: hresp/waits/errs %s, expected (0, 1, 0)" % (r_a[:3],)
    assert r_rd0[:3] == (0, 0, 0) and r_rd0[3] == a, "CTRL read %#x (resp %s) after the first write, expected %#x" % (r_rd0[3], r_rd0[:3], a)
    assert r_b[:3] == (0, 1, 0), "back-to-back CTRL write: hresp/waits/errs %s, expected (0, 1, 0)" % (r_b[:3],)
    assert r_rd1[:3] == (0, 0, 0), "CTRL read after the writes waited or errored: %s" % (r_rd1[:3],)
    assert r_rd1[3] == b, "CTRL read %#x straight after the writes, expected the second %#x" % (r_rd1[3], b)
    assert r_bad[:3] == (1, 1, 2), "illegal CTRL write: hresp/waits/errs %s, expected (1, 1, 2)" % (r_bad[:3],)
    assert r_div[:3] == (0, 0, 0), "CLKDIV write behind the ERROR: hresp/waits/errs %s, expected (0, 0, 0)" % (r_div[:3],)
    exp = (b & ~0xFF00) | (0x09 << 8)
    assert r_rd2[3] == exp, "CTRL %#x after the refused write and the CLKDIV write, expected %#x" % (r_rd2[3], exp)


@spi_m_test()
async def test_push_stall_then_error(dut):
    """V-SPIM-CHK-013: a stalled DATA store with an erroring transfer issued in
    the cycle it completes. The store keeps its wait states; the ERROR is the
    full two-cycle response with HREADYOUT high in the second cycle; and the
    transfer behind the ERROR completes normally.

    ahb_pipeline() only counts a transfer complete on a cycle with HREADYOUT
    high, so an ERROR whose second cycle stalled would show as a third error
    cycle, not as (1, 0, 2).
    """
    await init_test(dut)
    await configure(dut)
    W, R = 1, 0
    depth = fifo_depth(dut)
    fit = min(4, depth)
    await push_tx(dut, [0x11] * (depth - fit))      # the word store fills it
    res = await ahb_pipeline(dut, [
        (W, DATA, 0xDDCCBBAA, HSIZE_WORD),     # stalls one cycle per extra lane
        (W, STATUS, 0, HSIZE_WORD),             # STATUS is read-only: ERROR
        (R, STATUS, 0, HSIZE_WORD),
        (W, DATA, 0x5A, HSIZE_BYTE),            # FIFO now full: drops, no stall
        (R, 0x1C, 0, HSIZE_WORD),               # past the last register: ERROR
        (R, IRQ_STATUS, 0, HSIZE_WORD),
    ])
    store, err, st, store2, err2, irq = res
    exp_waits = fit - 1 if fit == 4 else fit
    assert store[:3] == (0, exp_waits, 0), "word store: %s, expected (0, %d, 0)" % (store[:3], exp_waits)
    assert err[:3] == (1, 0, 2), "STATUS write behind the stall: %s, expected (1, 0, 2)" % (err[:3],)
    assert st[:3] == (0, 0, 0), "STATUS read behind the ERROR: %s" % (st[:3],)
    assert st[3] & ST_TX_FULL, "STATUS %#x: TX not full after the word store" % st[3]
    assert store2[:3] == (0, 0, 0), "byte store into a full FIFO: %s, expected (0, 0, 0)" % (store2[:3],)
    assert err2[:3] == (1, 0, 2), "out-of-range read: %s, expected (1, 0, 2)" % (err2[:3],)
    assert irq[3] & IRQ_OVERFLOW, "IRQ_STATUS %#x: OVERFLOW not set by the dropped byte" % irq[3]


@spi_m_test()
async def test_data_store_cross(dut):
    """V-SPIM-COV-005: every DATA store size and offset against every TX FIFO
    occupancy, 0 to FIFO_DEPTH. Each store queues min(lanes, room) bytes, low
    lane first, with lanes - 1 wait states if they all fit and one per byte
    queued if not; OVERFLOW is set exactly when lanes were dropped. The bytes
    are checked on the wire, and every bin of the cross must be hit.
    """
    await init_test(dut)
    depth = fifo_depth(dut)
    stores = [(HSIZE_BYTE, o) for o in range(4)] + [(HSIZE_HALF, 0), (HSIZE_HALF, 2), (HSIZE_WORD, 0)]
    cross = Cross("spi_m DATA store", size=["byte", "half", "word"], offset=range(4),
                  occupancy=range(depth + 1),
                  legal=lambda size, offset, occupancy:
                      offset % {"byte": 1, "half": 2, "word": 4}[size] == 0)
    names = {HSIZE_BYTE: "byte", HSIZE_HALF: "half", HSIZE_WORD: "word"}
    lanes_of = {HSIZE_BYTE: 1, HSIZE_HALF: 2, HSIZE_WORD: 4}
    W = 1

    for occ in range(depth + 1):
        for size, off in stores:
            await reset_dut(dut)
            await configure(dut)
            fill = [0x10 + i for i in range(occ)]
            await push_tx(dut, fill)
            word = 0xD4C3B2A1
            n = lanes_of[size]
            lanes = [(word >> (8 * (off + i))) & 0xFF for i in range(n)]
            pushed = min(n, depth - occ)
            (res,) = await ahb_pipeline(dut, [(W, DATA + off, word, size)])
            exp_waits = n - 1 if pushed == n else pushed
            tag = "%s at +%d, occupancy %d" % (names[size], off, occ)
            assert res[:3] == (0, exp_waits, 0), "%s: %s, expected (0, %d, 0)" % (tag, res[:3], exp_waits)
            irq, _ = await ahb_read(dut, IRQ_STATUS)
            assert bool(irq & IRQ_OVERFLOW) == (pushed < n), "%s: OVERFLOW %s" % (tag, bool(irq & IRQ_OVERFLOW))

            sent = occ + pushed
            if sent:
                monitor = SpiMonitor(dut).start()
                await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=sent))
                await wait_not_busy(dut, ahb_read)
                await Timer(200, unit="ns")
                monitor.stop()
                expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE] + fill + lanes[:pushed], tag)
            cross.sample(size=names[size], offset=off, occupancy=occ)
    cross.check()


async def _wire_timing(dut, configs, payload, cmd_en=1):
    """Run a write in each (mode, CLKDIV) and return the wire-timing
    violations as messages.

    Pins are sampled once per HCLK (mid-cycle), so every figure is in HCLKs.
    A half SCK period is CLKDIV + 1 HCLKs. Criteria:
      * the bytes a slave samples on the rising edges (modes 0 and 3 both
        sample there) are the opcode and the payload;
      * MOSI set up before, and held after, every sampling edge for at least
        a half period (SPIM-ISSUE-034/036);
      * CS_N low at least a half period before the first SCK edge
        (SPIM-ISSUE-025), and high at least a half period after the last
        sampling edge (SPIM-ISSUE-035); never pulsed inside a transfer;
      * SCK at CPOL while CS_N is high; 8 SCK cycles per byte.
    cmd_en=0 sends the payload as a data-only write (no opcode byte).
    """
    bad = []
    for mode, clk_div in configs:
        pol = 1 if mode == 3 else 0
        half = clk_div + 1
        await configure(dut, cpol=pol, cpha=pol, clk_div=clk_div)
        await push_tx(dut, payload)
        samples = []
        done = False

        async def sample():
            while not done:
                await FallingEdge(dut.HCLK)
                samples.append((int(dut.spi_m_cs_n_o.value), int(dut.spi_m_sck_o.value),
                                int(dut.spi_m_mosi_o.value)))

        task = cocotb.start_soon(sample())
        await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=cmd_en, data_en=1,
                                           data_len=len(payload)))
        await wait_not_busy(dut, ahb_read)
        await ClockCycles(dut.HCLK, 8)
        done = True
        await ClockCycles(dut.HCLK, 2)
        task.cancel()

        tag = "mode %d, CLKDIV %d" % (mode, clk_div)
        sel = [i for i, (cs, _, _) in enumerate(samples) if cs == 0]
        if not sel:
            bad.append("%s: CS_N never fell" % tag)
            continue
        first, last = sel[0], sel[-1]
        if sel != list(range(first, last + 1)):
            bad.append("%s: CS_N pulsed inside a transfer" % tag)
        if any(cs and sck != pol for cs, sck, _ in samples):
            bad.append("%s: SCK left CPOL while deselected" % tag)
        # Up to and including the sample where CS_N rises: an SCK edge there
        # happened on the same HCLK edge as the deselect.
        edges = [i for i in range(first + 1, last + 2) if samples[i][1] != samples[i - 1][1]]
        rises = [e for e in edges if samples[e][1] == 1]
        sent = ([OP_SPI_WRITE] if cmd_en else []) + list(payload)
        if len(edges) != 2 * 8 * len(sent):
            bad.append("%s: %d SCK edges, expected %d" % (tag, len(edges), 2 * 8 * len(sent)))
            continue
        bits = [samples[e - 1][2] for e in rises]
        got = [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits), 8)]
        if got != sent:
            bad.append("%s: slave sampled %s, sent %s" % (
                tag, [hex(x) for x in got], [hex(x) for x in sent]))
        if edges[0] - first < half:
            bad.append("%s: CS_N setup %d HCLK, want >= %d" % (tag, edges[0] - first, half))
        if last + 1 - rises[-1] < half:
            bad.append("%s: CS_N hold after the last sampling edge %d HCLK, want >= %d"
                       % (tag, last + 1 - rises[-1], half))
        changes = [i for i in range(first, last + 2) if samples[i][2] != samples[i - 1][2]]
        for n, e in enumerate(rises):
            # samples[e] is the first with SCK high. A change at index c means
            # MOSI took its new value on the HCLK edge before samples[c].
            setup = e - max([c for c in changes if c < e] or [first])
            hold = min([c for c in changes if c >= e] or [last + 1]) - e
            if setup < half or hold < half:
                bad.append("%s: sampling edge %d (bit %d of byte %d): MOSI setup %d, hold %d HCLK, want >= %d"
                           % (tag, n, n % 8, n // 8, setup, hold, half))
    return bad


@spi_m_test()
async def test_rp2040_wire_timing(dut):
    """V-SPIM-CHK-003: the wire timing an SPI slave such as an RP2040 (PL022)
    needs, in modes 0 and 3 at CLKDIV 0, 1 and 7 (criteria in _wire_timing).
    Not met by design: in mode 0 a PL022 slave needs CS_N pulsed high between
    frames, and this master holds CS_N low for a whole transfer, so
    multi-byte transfers to an RP2040 slave need mode 3.
    """
    await init_test(dut)
    payload = [0xA5, 0x3C, 0xFF, 0x00][:fifo_depth(dut)]
    bad = await _wire_timing(dut, [(m, d) for m in (0, 3) for d in (0, 1, 7)], payload)
    for msg in bad:
        log.warning(msg)
    assert not bad, "%d wire-timing violations; first: %s" % (len(bad), bad[0])


@spi_m_test()
async def test_mode0_div0_byte_hold(dut):
    """SPIM-ISSUE-034 (fixed 17 Dec 2026): at CLKDIV 0, MOSI changed on a
    sampling edge once per byte. Every bit now has a half period (one HCLK)
    of setup and hold, byte boundaries included."""
    await init_test(dut)
    payload = [0x01, 0x80, 0x7F, 0xFE][:fifo_depth(dut)]
    bad = await _wire_timing(dut, [(0, 0), (3, 0)], payload)
    assert not bad, "%d violations; first: %s" % (len(bad), bad[0])


@spi_m_test()
async def test_mode3_last_edge_at_deselect(dut):
    """SPIM-ISSUE-035/036 (fixed 17 Dec 2026): in mode 3 the last sampling
    edge came on the HCLK edge CS_N rose, and every bit was presented a bit
    early for a trailing-edge slave. Now the slave sees the right bytes and
    CS_N rises a half period after the last sampling edge."""
    await init_test(dut)
    payload = [0xA5, 0x3C, 0xFF, 0x00][:fifo_depth(dut)]
    bad = await _wire_timing(dut, [(3, 0), (3, 1), (3, 7)], payload)
    assert not bad, "%d violations; first: %s" % (len(bad), bad[0])


@spi_m_test()
async def test_first_phase_not_cmd(dut):
    """A descriptor without a command phase starts in whichever phase comes
    first: the first bit then comes from ADDR or DATA, so it gets the same
    wire timing (data-only writes in modes 0/3 at CLKDIV 0/1). Address-only,
    dummy-only and data-only reads emit just their phase; an empty
    descriptor selects the slave without clocking it."""
    await init_test(dut)
    payload = [0xC3, 0x5A, 0x81, 0x7E][:fifo_depth(dut)]
    bad = await _wire_timing(dut, [(m, d) for m in (0, 3) for d in (0, 1)], payload, cmd_en=0)
    assert not bad, "%d violations; first: %s" % (len(bad), bad[0])

    # The FIFO held every byte before START, so no byte was ever late:
    # UNDERRUN (a byte needed while the TX FIFO is empty) must stay clear.
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert not irq & IRQ_UNDERRUN, "UNDERRUN set by writes whose bytes were all queued (0x%x)" % irq

    # Command first, bytes pushed only after the command phase has ended:
    # the data phase starts with nothing to send, waits with CS_N low, and
    # then sends the bytes in order. That one is a real underrun.
    await configure(dut)
    await ahb_write(dut, IRQ_STATUS, 0xFF)
    monitor = SpiMonitor(dut).start()
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=2))
    await ClockCycles(dut.HCLK, 16 * (TEST_CLKDIV + 1) + 40)
    assert int(dut.spi_m_cs_n_o.value) == 0, "transfer ended without its data"
    await push_tx(dut, [0x96, 0x69])
    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()
    expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE, 0x96, 0x69], "late-push MOSI stream")
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_UNDERRUN, "a data phase that waited for its bytes did not set UNDERRUN"

    for mode in (0, 3):
        pol = 1 if mode == 3 else 0
        await configure(dut, cpol=pol, cpha=pol)
        cases = [
            ("address only", dict(addr_en=1, addr_bytes=1), [0x56, 0x78], 16),
            ("dummy only", dict(dummy=3), None, 3),
            ("read only", dict(data_en=1, dir_read=1, data_len=2), None, 16),
            ("empty", dict(), [], 0),
        ]
        for what, fields, mosi, cycles in cases:
            monitor = SpiMonitor(dut).start()
            await ahb_write(dut, ADDR, 0x1234_5678)
            await ahb_write(dut, CMD, cmd_word(cmd_en=0, **fields))
            await wait_not_busy(dut, ahb_read)
            await Timer(200, unit="ns")
            monitor.stop()
            assert monitor.sck_cycles == cycles, \
                "mode %d, %s: %d SCK cycles, expected %d" % (mode, what, monitor.sck_cycles, cycles)
            if mosi is not None:
                expect_bytes(monitor.mosi_bytes, mosi, "mode %d, %s MOSI stream" % (mode, what))
            if fields.get("dir_read"):
                for _ in range(2):
                    await ahb_read(dut, DATA)
    assert int(dut.spi_m_sck_o.value) == 1


@spi_m_test()
async def test_cmd_store_behind_start(dut):
    """SPIM-ISSUE-040: START is registered, so for one cycle after the CMD
    store the core is still idle. A second CMD store in that cycle (two
    stores back to back) must be refused with CFG_ERR, not rewrite the
    descriptor of the transfer that is starting; and a STATUS read in that
    cycle must already report BUSY."""
    await init_test(dut)
    await configure(dut)
    W, R = 1, 0
    first = cmd_word(opcode=0xA1, cmd_en=1, addr_en=0, data_en=0)
    second = cmd_word(opcode=0x3B, cmd_en=1, addr_en=1, addr_bytes=3, data_en=1,
                      dir_read=1, data_len=4)

    monitor = SpiMonitor(dut).start()
    res = await ahb_pipeline(dut, [(W, CMD, first, HSIZE_WORD), (W, CMD, second, HSIZE_WORD)])
    assert all(r[0] == 0 for r in res), "CMD stores errored on the bus: %s" % (res,)
    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()
    expect_bytes(monitor.mosi_bytes, [0xA1], "MOSI for two back-to-back CMD stores")
    assert monitor.sck_cycles == 8, "%d SCK cycles, expected the first descriptor's 8" % monitor.sck_cycles
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_CFG_ERR, "the CMD store behind START did not set CFG_ERR (0x%x)" % irq
    cmd, _ = await ahb_read(dut, CMD)
    assert (cmd & ~1) == (first & ~1), "CMD reads %#x after the refused store, expected %#x" % (cmd, first & ~1)

    res = await ahb_pipeline(dut, [(W, CMD, first, HSIZE_WORD), (R, STATUS, 0, HSIZE_WORD)])
    assert res[1][3] & ST_BUSY, "STATUS read straight after START reported idle (0x%x)" % res[1][3]
    await wait_not_busy(dut, ahb_read)


@spi_m_test()
async def test_read_keeps_queued_tx_byte(dut):
    """A byte queued for a later write survives a read in between: after a
    write, tx_hold prefetches the next queued byte, and a read data phase
    must not consume it (SPIM-ISSUE-041)."""
    await init_test(dut)
    await configure(dut)
    await push_tx(dut, [0x11, 0x22])
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=2))
    await push_tx(dut, [0x33])                   # for the next write, not this one
    await wait_not_busy(dut, ahb_read)
    await ClockCycles(dut.HCLK, 8)               # tx_hold prefetches 0x33 here
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_READ, cmd_en=1, data_en=1, dir_read=1,
                                       data_len=1))
    await wait_not_busy(dut, ahb_read)
    await ahb_read(dut, DATA)
    monitor = SpiMonitor(dut).start()
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=1))
    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()
    expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE, 0x33], "write after a read, with a byte left queued")


@spi_m_test()
async def test_status_write_error(dut):
    """STATUS is read-only: a write must error."""
    await init_test(dut)
    hresp = await ahb_write(dut, STATUS, 0x1234_5678)
    assert hresp == 1, "write to read-only STATUS did not produce HRESP"


@spi_m_test()
async def test_cfg_err_start_while_busy(dut):
    """START while BUSY sets CFG_ERR and does not disturb the transfer."""
    await init_test(dut)
    await configure(dut)

    monitor = SpiMonitor(dut).start()
    await push_tx(dut, [0xA5])
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1,
                                       data_en=1, data_len=1))

    # Second START while the first is still running.
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_READ, cmd_en=1))
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_CFG_ERR, "CFG_ERR not set for START while BUSY"

    await wait_not_busy(dut, ahb_read)
    monitor.stop()
    # The original descriptor must have survived.
    expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE, 0xA5],
                 "MOSI after a rejected second START")


@spi_m_test()
async def test_ctrl_cmd_byte_lane_isolation(dut):
    """SPIM-ISSUE-033: byte and halfword writes to CTRL and CMD touch only
    the fields in their own lanes (the UART L1 bug, in this block).

    Every sub-word write puts junk on the lanes it does not select. Before
    the fix, CTRL and CMD were gated on lane 0 only and loaded every field
    from HWDATA, so a byte write to CTRL+0 took CLKDIV and the interrupt
    enables from the junk, and a write that missed lane 0 did nothing.
    """
    await init_test(dut)

    def lanes(value, offset, size):
        n = {HSIZE_BYTE: 1, HSIZE_HALF: 2}[size]
        mask = ((1 << (8 * n)) - 1) << (8 * offset)
        return mask, (value & mask) | (0xA5A5_A5A5 & ~mask & 0xFFFF_FFFF)

    async def check(reg, offset, size, value, expect, what):
        _, data = lanes(value, offset, size)
        assert await ahb_write(dut, reg + offset, data, size=size) == 0, \
            "%s errored" % what
        got, _ = await ahb_read(dut, reg)
        assert got == expect, "%s: 0x%08x, expected 0x%08x" % (what, got, expect)

    # CTRL: mode 0, enabled, CLKDIV 0x12, IE_COMPLETE.
    base = ctrl_word(clk_div=0x12, enable=1, ie_complete=1)
    await ahb_write(dut, CTRL, base)
    # Lane 1 only: CLKDIV changes, nothing else.
    exp = (base & ~0xFF00) | 0x3400
    await check(CTRL, 1, HSIZE_BYTE, 0x3400, exp, "CTRL+1 byte (CLKDIV)")
    # Halfword to +2: the interrupt enables only.
    exp = (exp & ~0x3_0000) | (1 << 17)
    await check(CTRL, 2, HSIZE_HALF, (1 << 17), exp, "CTRL+2 halfword (IE)")
    # Lane 0 only, mode 3 (lane-0 junk must not form an illegal pair, so
    # drive the whole lane): CLKDIV and the enables keep their values.
    exp = (exp & ~0xFF) | 0x0B
    await check(CTRL, 0, HSIZE_BYTE, 0x0B, exp, "CTRL+0 byte (mode, ENABLE)")

    # CMD: a descriptor without START, then patch one lane at a time.
    desc = cmd_word(opcode=0x9A, cmd_en=1, addr_en=1, addr_bytes=2,
                    data_en=1, dir_read=1, dummy=8, data_len=4, start=0)
    await ahb_write(dut, CMD, desc)
    # Lane 3 holds DATA_LEN[7:4] and the flush bits; write no flush.
    exp = (desc & ~0x0F00_0000) | 0x0700_0000
    await check(CMD, 3, HSIZE_BYTE, 0x0700_0000, exp, "CMD+3 byte (DATA_LEN high)")
    # Lane 1 holds OPCODE[7] and ADDR_EN..DUMMY[0]; START (lane 0) untouched.
    exp = (exp & ~0xFF00) | 0x5500
    await check(CMD, 1, HSIZE_BYTE, 0x5500, exp, "CMD+1 byte")
    # Halfword to +2: DUMMY[4:1] and DATA_LEN.
    exp = (exp & ~0xFFFF_0000 & 0x0FFF_FFFF) | 0x0012_0000
    await check(CMD, 2, HSIZE_HALF, 0x0012_0000, exp, "CMD+2 halfword")
    # Nothing above launched a transfer.
    status, _ = await ahb_read(dut, STATUS)
    assert not status & ST_BUSY, "a CMD write without START launched a transfer"

    # A CTRL write that misses lane 0 while BUSY is still refused.
    await ahb_write(dut, CTRL, ctrl_word(clk_div=TEST_CLKDIV, enable=1))
    await push_tx(dut, [0xA5])
    await ahb_write(dut, CMD, cmd_word(opcode=OP_SPI_WRITE, cmd_en=1,
                                       data_en=1, data_len=1))
    before, _ = await ahb_read(dut, CTRL)
    await ahb_write(dut, CTRL + 1, 0x7700, size=HSIZE_BYTE)
    after, _ = await ahb_read(dut, CTRL)
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert after == before, "CTRL+1 write landed while BUSY"
    assert irq & IRQ_CFG_ERR, "CTRL+1 write while BUSY did not set CFG_ERR"
    await wait_not_busy(dut, ahb_read)


# ---------------------------------------------------------------------------
# Transaction tests -- the four commands of GRPR-SPIM-006
# ---------------------------------------------------------------------------

@spi_m_test()
async def test_spi_write(dut):
    """SPI_WRITE (0x02): opcode + 24-bit address + data, all on MOSI.

    Covers SPIM-ISSUE-001/-002/-010/-012: opcode present, 8 SCK per byte,
    the low-order address bytes in order, and no leading 0x00 data byte.
    """
    await init_test(dut)
    await configure(dut)

    spi_addr = 0x0012_3456
    payload = [0xDE, 0xAD, 0xBE][:fifo_depth(dut)]

    monitor = SpiMonitor(dut).start()

    await ahb_write(dut, ADDR, spi_addr)
    await push_tx(dut, payload)
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_WRITE, cmd_en=1,
        addr_en=1, addr_bytes=2,          # 3 address bytes
        data_en=1, dir_read=0,
        data_len=len(payload),
    ))

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expected = [OP_SPI_WRITE, 0x12, 0x34, 0x56] + payload
    expect_bytes(monitor.mosi_bytes, expected, "SPI_WRITE MOSI stream")

    # GRPR-SPIM-016: exactly 8 SCK cycles per byte, no dummy phase.
    assert monitor.sck_cycles == 8 * len(expected), \
        "SPI_WRITE used %d SCK cycles, expected %d" % (
            monitor.sck_cycles, 8 * len(expected))

    # GRPR-SPIM-017: CS_N deasserted exactly once, at the end.
    assert monitor.cs_windows == 1, \
        "expected 1 CS_N window, saw %d" % monitor.cs_windows
    assert int(dut.spi_m_cs_n_o.value) == 1, "CS_N still low after the transfer"

    # GRPR-SPIM-008: completion flag.
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_TXN_COMPLETE, "TXN_COMPLETE not set after SPI_WRITE"


@spi_m_test()
async def test_fast_write(dut):
    """FAST_WRITE (0x38): same shape as SPI_WRITE with a different opcode."""
    await init_test(dut)
    await configure(dut)

    spi_addr = 0x00AB_CDEF
    payload = [0x01, 0x02]

    monitor = SpiMonitor(dut).start()

    await ahb_write(dut, ADDR, spi_addr)
    await push_tx(dut, payload)
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_FAST_WRITE, cmd_en=1,
        addr_en=1, addr_bytes=2,
        data_en=1, dir_read=0,
        data_len=len(payload),
    ))

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expected = [OP_FAST_WRITE, 0xAB, 0xCD, 0xEF] + payload
    expect_bytes(monitor.mosi_bytes, expected, "FAST_WRITE MOSI stream")
    assert monitor.sck_cycles == 8 * len(expected), \
        "FAST_WRITE used %d SCK cycles, expected %d" % (
            monitor.sck_cycles, 8 * len(expected))


@spi_m_test()
async def test_spi_read(dut):
    """SPI_READ (0x03): opcode + address out, data in on MISO, no dummy.

    Covers SPIM-ISSUE-007/-009/-011: the RX FIFO must hold exactly the data
    phase bytes -- not the command or address phases -- and MOSI must not
    drain the TX FIFO during a read.
    """
    await init_test(dut)
    await configure(dut)

    spi_addr = 0x0000_1234
    # The slave model shifts these out from the first SCK edge; the command
    # and address phases consume the first 4 bytes, so pad them.
    read_data = [0x55, 0x66, 0x77][:fifo_depth(dut)]
    miso_stream = [0x00, 0x00, 0x00, 0x00] + read_data

    monitor = SpiMonitor(dut, miso_data=miso_stream).start()

    await ahb_write(dut, ADDR, spi_addr)
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_READ, cmd_en=1,
        addr_en=1, addr_bytes=2,
        data_en=1, dir_read=1,
        data_len=len(read_data),
    ))

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    # MOSI carries only the command and address phases -- SPIM-ISSUE-009.
    expected_mosi = [OP_SPI_READ, 0x00, 0x12, 0x34]
    got_mosi = monitor.mosi_bytes[:len(expected_mosi)]
    expect_bytes(got_mosi, expected_mosi, "SPI_READ MOSI stream")

    # Total SCK: 1 opcode + 3 address + the data bytes.
    assert monitor.sck_cycles == 8 * (4 + len(read_data)), \
        "SPI_READ used %d SCK cycles, expected %d" % (monitor.sck_cycles, 8 * (4 + len(read_data)))

    # The RX FIFO holds exactly the data-phase bytes.
    received = []
    for _ in range(len(read_data)):
        status, _ = await ahb_read(dut, STATUS)
        assert not (status & ST_RX_EMPTY), "RX FIFO empty too early"
        value, _ = await ahb_read(dut, DATA)
        received.append(value & 0xFF)

    expect_bytes(received, read_data, "SPI_READ RX data")

    status, _ = await ahb_read(dut, STATUS)
    assert status & ST_RX_EMPTY, \
        "RX FIFO not empty after popping all data -- extra bytes captured"


@spi_m_test()
async def test_fast_read(dut):
    """FAST_READ (0x0B): opcode + address + 8 dummy SCK cycles, then data.

    Covers SPIM-ISSUE-006: DUMMY counts whole SCK cycles, not half periods.
    """
    await init_test(dut)
    await configure(dut)

    spi_addr = 0x0000_0010
    read_data = [0xC3, 0x3C]
    # 1 opcode + 3 address + 1 dummy byte-time = 5 bytes before data.
    miso_stream = [0x00] * 5 + read_data

    monitor = SpiMonitor(dut, miso_data=miso_stream).start()

    await ahb_write(dut, ADDR, spi_addr)
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_FAST_READ, cmd_en=1,
        addr_en=1, addr_bytes=2,
        data_en=1, dir_read=1,
        dummy=FAST_READ_DUMMY,
        data_len=len(read_data),
    ))

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expected_mosi = [OP_FAST_READ, 0x00, 0x00, 0x10]
    expect_bytes(monitor.mosi_bytes[:4], expected_mosi, "FAST_READ MOSI stream")

    # 4 bytes out + 8 dummy cycles + 2 bytes in.
    expected_sck = 8 * 4 + FAST_READ_DUMMY + 8 * len(read_data)
    assert monitor.sck_cycles == expected_sck, \
        "FAST_READ used %d SCK cycles, expected %d (DUMMY miscounted?)" % (
            monitor.sck_cycles, expected_sck)

    received = []
    for _ in range(len(read_data)):
        value, _ = await ahb_read(dut, DATA)
        received.append(value & 0xFF)
    expect_bytes(received, read_data, "FAST_READ RX data")


@spi_m_test()
async def test_mode3(dut):
    """GRPR-SPIM-002/-009: the same transfer works in mode 3 (CPOL=CPHA=1)."""
    await init_test(dut)
    await configure(dut, cpol=1, cpha=1)

    # SCK must idle high in mode 3.
    await Timer(100, unit="ns")
    assert int(dut.spi_m_sck_o.value) == 1, "SCK does not idle high in mode 3"

    payload = [0x5A]
    monitor = SpiMonitor(dut, cpol=1, cpha=1).start()

    await push_tx(dut, payload)
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=len(payload),
    ))

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE] + payload,
                 "mode 3 MOSI stream")
    assert int(dut.spi_m_sck_o.value) == 1, "SCK not back to idle high after mode 3"


@spi_m_test()
async def test_cmd_only_transfer(dut):
    """A command-only descriptor emits exactly one byte. GRPR-SPIM-016."""
    await init_test(dut)
    await configure(dut)

    monitor = SpiMonitor(dut).start()
    await ahb_write(dut, CMD, cmd_word(opcode=0x66, cmd_en=1,
                                       addr_en=0, data_en=0))
    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expect_bytes(monitor.mosi_bytes, [0x66], "command-only MOSI stream")
    assert monitor.sck_cycles == 8, \
        "command-only used %d SCK cycles, expected 8" % monitor.sck_cycles


@spi_m_test()
async def test_addr_bytes_widths(dut):
    """ADDR_BYTES selects the low-order N+1 bytes, MSB first. SPIM-ISSUE-012."""
    await init_test(dut)
    await configure(dut)

    cases = [
        (0, [0x78]),
        (1, [0x56, 0x78]),
        (2, [0x34, 0x56, 0x78]),
        (3, [0x12, 0x34, 0x56, 0x78]),
    ]

    for addr_bytes, expected_addr in cases:
        monitor = SpiMonitor(dut).start()
        await ahb_write(dut, ADDR, 0x1234_5678)
        await ahb_write(dut, CMD, cmd_word(
            opcode=OP_SPI_READ, cmd_en=1,
            addr_en=1, addr_bytes=addr_bytes,
            data_en=0,
        ))
        await wait_not_busy(dut, ahb_read)
        await Timer(200, unit="ns")
        monitor.stop()

        expect_bytes(monitor.mosi_bytes, [OP_SPI_READ] + expected_addr,
                     "ADDR_BYTES=%d MOSI stream" % addr_bytes)


@spi_m_test()
async def test_clkdiv_ratio(dut):
    """GRPR-SPIM-010/013: SCK period is 2 * (CLKDIV + 1) system clocks with a
    50 % duty cycle, at the fastest (0), a middle (3) and the slowest (255)
    divider (V-SPIM-CHK-008)."""
    await init_test(dut)

    for clk_div in (0, 3, 255):
        await configure(dut, clk_div=clk_div)
        await ahb_write(dut, CMD, cmd_word(opcode=0x9F, cmd_en=1, data_en=0))

        # Time a rising edge, the falling edge after it and the next rising edge.
        await RisingEdge(dut.spi_m_sck_o)
        start = cocotb.utils.get_sim_time(unit="ns")
        await FallingEdge(dut.spi_m_sck_o)
        high = cocotb.utils.get_sim_time(unit="ns") - start
        await RisingEdge(dut.spi_m_sck_o)
        period = cocotb.utils.get_sim_time(unit="ns") - start

        expected = 2 * (clk_div + 1) * CLK_PERIOD_NS
        assert period == expected, \
            "SCK period %d ns, expected %d ns for CLKDIV=%d" % (
                period, expected, clk_div)
        assert high == expected // 2, \
            "SCK high for %d of %d ns at CLKDIV=%d" % (high, period, clk_div)

        await wait_not_busy(dut, ahb_read, timeout_cycles=40000)


@spi_m_test()
async def test_tx_fifo_stall(dut):
    """SPIM-SPEC-009: a data phase longer than the FIFO stalls, then resumes.

    The block holds CS_N low and stops SCK when the TX FIFO runs dry, so a
    transfer longer than FIFO_DEPTH completes as the CPU keeps feeding it.
    """
    await init_test(dut)
    await configure(dut)

    depth = fifo_depth(dut)
    payload = [0x10 * (i + 1) for i in range(depth + 2)]   # two more than the FIFO holds
    monitor = SpiMonitor(dut).start()

    await push_tx(dut, payload[:depth])
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=len(payload),
    ))

    # Feed the rest once the FIFO has drained a little.
    for byte in payload[depth:]:
        for _ in range(2000):
            status, _ = await ahb_read(dut, STATUS)
            if status & ST_TX_EMPTY:
                break
            await RisingEdge(dut.HCLK)
        await push_tx(dut, [byte])

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE] + payload,
                 "stalled SPI_WRITE MOSI stream")
    assert monitor.cs_windows == 1, \
        "CS_N deasserted mid-stall (%d windows)" % monitor.cs_windows


@spi_m_test()
async def test_word_push_wait_states(dut):
    """SPIM-ISSUE-017: a 32-bit DATA store queues four bytes and stalls the bus.

    small_sync_fifo takes one write per cycle, so the four byte lanes of a
    word store are serialised over four cycles. The block holds HREADYOUT low
    until the last lane is accepted, which is what lets firmware hand over
    four bytes in a single store instead of four byte stores.

    Two things are checked, because either alone would pass for the wrong
    reason: the wire has to carry all four bytes in lane order, *and* the
    store has to have actually stalled. Without the stall the lanes are
    latched and drained in the background, which puts the same bytes on the
    wire - so the MOSI check alone would not notice the bus never waited.
    """
    await init_test(dut)
    await configure(dut)

    payload = [0xAA, 0xBB, 0xCC, 0xDD]      # sent low lane first
    fit = min(4, fifo_depth(dut))           # FIFO_DEPTH 2 takes two lanes
    monitor = SpiMonitor(dut).start()

    # Count wait states across the word store: HREADYOUT low on a falling edge
    # while the transfer is outstanding is one wait state. Sampling on the
    # falling edge matches the BFM's own data phase in hw/tb/tb_utils.
    waits = 0

    async def count_waits():
        nonlocal waits
        while True:
            await FallingEdge(dut.HCLK)
            if int(dut.HREADYOUT.value) == 0:
                waits += 1

    counter = cocotb.start_soon(count_waits())

    # One 32-bit store carrying all four bytes, low lane first.
    word = payload[0] | (payload[1] << 8) | (payload[2] << 16) | (payload[3] << 24)
    hresp = await ahb_write(dut, DATA, word, size=HSIZE_WORD)
    assert hresp == 0, "word DATA store errored"

    counter.kill()

    # Four lanes, one per cycle: the first retires the transfer, so three
    # wait states. Zero would mean the stall never happened. With FIFO_DEPTH
    # 2, two lanes land and the cycle that finds the FIFO full ends it.
    expected_waits = 3 if fit == 4 else fit
    assert waits == expected_waits, \
        "word DATA store took %d wait states, expected %d" % (waits, expected_waits)

    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_WRITE, cmd_en=1, data_en=1, data_len=fit,
    ))

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    # All four bytes, in lane order, from the one store.
    expect_bytes(monitor.mosi_bytes, [OP_SPI_WRITE] + payload[:fit],
                 "word-push MOSI stream")

    # The stall is flow control, not an error: nothing was dropped, unless
    # the FIFO is too small for the word.
    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert bool(irq & IRQ_OVERFLOW) == (fit < 4), \
        "OVERFLOW %s on a word push into a %d-entry FIFO" % (bool(irq & IRQ_OVERFLOW), fifo_depth(dut))


@spi_m_test()
async def test_byte_push_is_zero_wait(dut):
    """A byte-at-a-time DATA store still costs no wait states.

    The stall exists for the multi-lane case only. A single-lane store is
    accepted in the cycle it lands, so the common driver path - the byte loop
    in sw/src/drivers/spi_m/spi_m.c - must not have become slower.
    """
    await init_test(dut)
    await configure(dut)

    waits = 0

    async def count_waits():
        nonlocal waits
        while True:
            await FallingEdge(dut.HCLK)
            if int(dut.HREADYOUT.value) == 0:
                waits += 1

    counter = cocotb.start_soon(count_waits())
    await push_tx(dut, [0x5A, 0xA5])
    counter.kill()

    assert waits == 0, \
        "byte DATA stores took %d wait states, expected none" % waits


@spi_m_test()
async def test_fifo_flush(dut):
    """CMD.TX_FLUSH / RX_FLUSH empty the FIFOs. SPIM-ISSUE-022."""
    await init_test(dut)
    await configure(dut)

    await push_tx(dut, [0x11, 0x22])
    status, _ = await ahb_read(dut, STATUS)
    assert not (status & ST_TX_EMPTY), "TX FIFO reads empty after 2 pushes"

    # Flush without starting a transfer.
    await ahb_write(dut, CMD, cmd_word(cmd_en=0, data_en=0, start=0,
                                       tx_flush=1, rx_flush=1))
    await RisingEdge(dut.HCLK)
    await RisingEdge(dut.HCLK)

    status, _ = await ahb_read(dut, STATUS)
    assert status & ST_TX_EMPTY, "TX FIFO not empty after TX_FLUSH"
    assert status & ST_RX_EMPTY, "RX FIFO not empty after RX_FLUSH"


@spi_m_test()
async def test_reset_mid_transfer_drops(dut):
    """A reset mid-transfer drops the transaction outright (SPIM-SPEC-007).

    The block does not resume or replay: CS_N returns high, STATUS goes back
    to its reset value with both FIFOs empty, and only whatever bytes had
    already been clocked out are on the wire.
    """
    await init_test(dut)
    await configure(dut)

    monitor = SpiMonitor(dut).start()
    await ahb_write(dut, ADDR, 0x0012_3456)
    await push_tx(dut, [0xDE, 0xAD, 0xBE])
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_WRITE, cmd_en=1,
        addr_en=1, addr_bytes=2,
        data_en=1, dir_read=0, data_len=3,
    ))

    # Let the command phase get under way, then reset mid-flight.
    for _ in range(40):
        await RisingEdge(dut.HCLK)
    assert int(dut.spi_m_cs_n_o.value) == 0, "CS_N not asserted mid-transfer"

    await reset_dut(dut)
    monitor.stop()

    assert int(dut.spi_m_cs_n_o.value) == 1, "CS_N still low after reset"

    status, _ = await ahb_read(dut, STATUS)
    assert status == 0x0000_000A, \
        "STATUS 0x%02x after reset, expected the 0x0A reset value" % status

    # Nothing is retried: the transfer does not restart on its own.
    await Timer(2000, unit="ns")
    assert int(dut.spi_m_cs_n_o.value) == 1, "transfer resumed after reset"
    assert monitor.cs_windows == 1, \
        "%d CS_N windows -- the dropped transfer was replayed" % \
        monitor.cs_windows


@spi_m_test()
async def test_disable_mid_transfer_completes(dut):
    """Clearing CTRL.ENABLE does not kill a transfer already under way.

    A CTRL write while BUSY is ignored and flags CFG_ERR (GRPR-SPIM-016), so
    ENABLE cannot drop mid-transfer: the transaction runs to completion and
    puts its whole byte stream on the wire.
    """
    await init_test(dut)
    await configure(dut)

    payload = [0xDE, 0xAD, 0xBE][:fifo_depth(dut)]
    monitor = SpiMonitor(dut).start()

    await ahb_write(dut, ADDR, 0x0012_3456)
    await push_tx(dut, payload)
    await ahb_write(dut, CMD, cmd_word(
        opcode=OP_SPI_WRITE, cmd_en=1,
        addr_en=1, addr_bytes=2,
        data_en=1, dir_read=0, data_len=len(payload),
    ))

    for _ in range(40):
        await RisingEdge(dut.HCLK)
    assert int(dut.spi_busy.value) == 1, "not busy yet -- test set up wrong"

    # Try to disable mid-transfer. The write is rejected, not applied.
    await ahb_write(dut, CTRL, ctrl_word(clk_div=TEST_CLKDIV, enable=0))

    irq, _ = await ahb_read(dut, IRQ_STATUS)
    assert irq & IRQ_CFG_ERR, "CTRL write while BUSY did not flag CFG_ERR"

    await wait_not_busy(dut, ahb_read)
    await Timer(200, unit="ns")
    monitor.stop()

    expect_bytes(monitor.mosi_bytes,
                 [OP_SPI_WRITE, 0x12, 0x34, 0x56] + payload,
                 "MOSI stream after a rejected mid-transfer disable")
    assert monitor.cs_windows == 1, \
        "%d CS_N windows, expected 1" % monitor.cs_windows

    # ENABLE survived the rejected write.
    ctrl, _ = await ahb_read(dut, CTRL)
    assert ctrl & (1 << 3), "ENABLE was cleared by a write that BUSY rejected"


@spi_m_test()
async def test_irq_output(dut):
    """GRPR-SPIM-008: irq asserts on completion when enabled, clears on W1C."""
    await init_test(dut)

    await ahb_write(dut, CTRL, ctrl_word(clk_div=TEST_CLKDIV, enable=1,
                                         ie_complete=1))
    await ahb_write(dut, IRQ_EN, IRQ_TXN_COMPLETE)

    assert int(dut.irq.value) == 0, "irq asserted before any transfer"

    await ahb_write(dut, CMD, cmd_word(opcode=0x9F, cmd_en=1, data_en=0))
    await wait_not_busy(dut, ahb_read)
    await Timer(100, unit="ns")

    assert int(dut.irq.value) == 1, "irq not asserted after completion"

    await ahb_write(dut, IRQ_STATUS, IRQ_TXN_COMPLETE)
    await Timer(50, unit="ns")
    assert int(dut.irq.value) == 0, "irq not cleared after W1C"
