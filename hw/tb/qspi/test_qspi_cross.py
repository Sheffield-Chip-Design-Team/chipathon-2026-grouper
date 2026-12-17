"""V-QSPI-COV-004 (GRPR-QSPI-008): the coverage model in section 1a of
docs/blocks/qspi/verification.md, each bin self-checked on the wire.

1. QUAD_MODE x TARGET x ADDR_EN x DATA_EN x DIR x DUMMY (0, 1, 8, 255):
   128 manual commands. Each one either runs, and is checked SCK by SCK
   (opcode, address, dummy and data groups, who drives SIO, the received
   word), or is refused by the tCEM policy and checked for the right STATUS
   flag and for CE# never falling. Which it should be comes from a model of
   the START checks, not from the RTL.
2. SPI mode 0/3 x CLKDIV (0, 1, 255): a NOR read with address, dummy and
   data in each.
3. Every START refusal reason, alone and together (bad SPI mode, PSRAM tCEM
   policy, PSRAM address past 8 MiB, NOR write protection, and START while
   BUSY), checked flag by flag.
4. A W1C clear of DONE landing in the cycle DONE is set, and one cycle either
   side. The hardware event must win. The error flags cannot coincide with
   a STATUS write: each comes from a bus transfer, and there is one bus.
"""

import itertools
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, First, RisingEdge, Timer, ValueChange

from hw.tb.tb_utils.ahb_utils import ahb_write
from hw.tb.tb_utils.coverage import Cross
from hw.tb.qspi.test_qspi import (
    CTRL_CLKDIV_SHIFT,
    CTRL_CPHA,
    CTRL_CPOL,
    CTRL_FLASH_WRITE_EN,
    CTRL_IE_DONE,
    CTRL_QUAD_MODE,
    HCLK_PERIOD_NS,
    REG_ADDR,
    REG_CMD,
    REG_CTRL,
    REG_DATA,
    REG_STATUS,
    STATUS_ADDR_ERR,
    STATUS_BUSY,
    STATUS_CFG_ERR,
    STATUS_DONE,
    STATUS_RX_VALID,
    STATUS_WRITE_BLOCKED,
    ahb_word_to_wire,
    make_cmd,
    read_reg,
    reset_dut,
    wait_status,
    write_reg,
)

PSRAM_MAX_DUMMY = 8
ERR_FLAGS = STATUS_CFG_ERR | STATUS_WRITE_BLOCKED | STATUS_ADDR_ERR
NOR_READ_ONLY = {0x03, 0x0B, 0x3B, 0xBB, 0x6B, 0xEB, 0x9E, 0x9F, 0xAF, 0x5A, 0x05, 0x70,
                 0x85, 0x65, 0xB5, 0x4B, 0xE8, 0x04, 0x66, 0x99}
# Bare PSRAM opcodes with side effects on the block's init tracking.
AVOID = {0x35, 0x99, 0xF5}


def ce_for(target):
    return 0b01 if target else 0b10


def refusal(*, ctrl, target, addr_en, data_en, read, dummy, opcode, address, busy=False):
    """The START checks, written from the spec (GRPR-QSPI-008..), as the
    STATUS error flags a START should set. 0 means it runs."""
    if busy:
        return STATUS_CFG_ERR
    cpha, cpol = ctrl & CTRL_CPHA, (ctrl & CTRL_CPOL) >> 1
    quad = bool(ctrl & CTRL_QUAD_MODE)
    clkdiv = (ctrl >> CTRL_CLKDIV_SHIFT) & 0xFF
    fwe = bool(ctrl & CTRL_FLASH_WRITE_EN)
    flags = 0
    if cpha != cpol or (not target and (clkdiv != 0 or ((addr_en or data_en) and not quad)
                                        or (data_en and dummy > PSRAM_MAX_DUMMY))):
        flags |= STATUS_CFG_ERR
    if addr_en and not target and (address >> 23) & 1:
        flags |= STATUS_ADDR_ERR
    if target and not fwe and ((data_en and not read) or opcode not in NOR_READ_ONLY):
        flags |= STATUS_WRITE_BLOCKED
    return flags


async def wire(dut, *, ce, quad, groups_out, n_dummy, rx_groups, read):
    """Follow one CE# assertion SCK by SCK. groups_out are what the block
    must send (opcode, address, write data); then n_dummy released cycles;
    then rx_groups driven by us (read) or more groups_out (write)."""
    w = 4 if quad else 1
    n_out = len(groups_out)
    total = n_out + n_dummy + (len(rx_groups) if read else 0)
    while int(dut.qspi_ce_n_o.value) != ce:
        await ValueChange(dut.qspi_ce_n_o)
    seen, errs, k = [], [], 0
    while True:
        rise, fall, cev = RisingEdge(dut.qspi_sck_o), FallingEdge(dut.qspi_sck_o), ValueChange(dut.qspi_ce_n_o)
        fired = await First(rise, fall, cev)
        await Timer(1, unit="ps")
        if int(dut.qspi_ce_n_o.value) != ce:
            break
        if fired is fall:
            # Drive the group for the next rising edge.
            j = k - n_out - n_dummy
            if read and 0 <= j < len(rx_groups):
                g = rx_groups[j]
                dut.qspi_sio_i.value = g if quad else (g << 1)
            continue
        if fired is not rise:
            continue
        oe = int(dut.qspi_sio_oe.value)
        driving = k < n_out
        want_oe = (0b1111 if driving else 0) if quad else (0b1101 if driving else 0b1100)
        if oe != want_oe:
            errs.append(f"SCK {k}: OE 0b{oe:04b}, want 0b{want_oe:04b}")
        if driving:
            seen.append(int(dut.qspi_sio_o.value) & ((1 << w) - 1))
        k += 1
    dut.qspi_sio_i.value = 0
    if k != total:
        errs.append(f"{k} SCK rising edges while selected, want {total}")
    if seen != groups_out[:len(seen)] or len(seen) != n_out:
        errs.append(f"sent {seen}, want {groups_out}")
    return errs


def to_groups(value, bits, w):
    return [(value >> s) & ((1 << w) - 1) for s in range(bits - w, -1, -w)]


async def run_cmd(dut, rng, *, ctrl, target, addr_en, data_en, read, dummy, opcode, address):
    """One START, checked against the model. Returns 'ran' or 'refused'."""
    quad = bool(ctrl & CTRL_QUAD_MODE)
    w = 4 if quad else 1
    await write_reg(dut, REG_CTRL, ctrl)
    await write_reg(dut, REG_ADDR, address)
    tx = rng.getrandbits(32)
    await write_reg(dut, REG_DATA, tx)
    await write_reg(dut, REG_STATUS, 0x7C)
    want = refusal(ctrl=ctrl, target=target, addr_en=addr_en, data_en=data_en, read=read,
                   dummy=dummy, opcode=opcode, address=address)
    rx = rng.getrandbits(32)
    out = to_groups(opcode, 8, w)
    if addr_en:
        out += to_groups(address, 24, w)
    if data_en and not read:
        out_tail = to_groups(ahb_word_to_wire(tx), 32, w)
    else:
        out_tail = []
    rx_groups = to_groups(ahb_word_to_wire(rx), 32, w) if (data_en and read) else []
    n_dummy = dummy if data_en else 0
    tag = (f"quad={int(quad)} target={target} addr={int(addr_en)} data={int(data_en)} "
           f"dir={'rd' if read else 'wr'} dummy={dummy}")

    mon = None
    if not want:
        if out_tail:
            # Write data follows the dummy cycles: send it as driven groups
            # after the dummies by checking it separately.
            mon = cocotb.start_soon(wire_write(dut, ce=ce_for(target), quad=quad, head=out,
                                               n_dummy=n_dummy, tail=out_tail))
        else:
            mon = cocotb.start_soon(wire(dut, ce=ce_for(target), quad=quad, groups_out=out,
                                         n_dummy=n_dummy, rx_groups=rx_groups, read=read))
    await write_reg(dut, REG_CMD, make_cmd(opcode, start=True, read=read, addr_en=addr_en,
                                           data_en=data_en, target=target, dummy=dummy))
    if want:
        status = await read_reg(dut, REG_STATUS)
        assert status & ERR_FLAGS == want, f"{tag}: STATUS {status:#x}, want flags {want:#x}"
        assert not status & (STATUS_BUSY | STATUS_DONE), f"{tag}: refused START still ran ({status:#x})"
        assert int(dut.qspi_ce_n_o.value) == 0b11, f"{tag}: CE# fell on a refused START"
        return "refused"
    status = await read_reg(dut, REG_STATUS)
    assert not status & ERR_FLAGS, f"{tag}: refused (STATUS {status:#x}); the model says it runs"
    status = await wait_status(dut, STATUS_DONE, STATUS_DONE, max_reads=50000)
    errs = await mon
    assert not errs, f"{tag}: " + "; ".join(errs[:4])
    assert not status & ERR_FLAGS, f"{tag}: STATUS {status:#x}"
    if data_en and read:
        assert status & STATUS_RX_VALID, f"{tag}: no RX_VALID"
        got = await read_reg(dut, REG_DATA)
        assert got == rx, f"{tag}: DATA {got:#010x}, flash sent {rx:#010x}"
    else:
        assert not status & STATUS_RX_VALID, f"{tag}: RX_VALID without a read"
    return "ran"


async def wire_write(dut, *, ce, quad, head, n_dummy, tail):
    """As wire(), for a write: head groups, released dummies, tail groups."""
    w = 4 if quad else 1
    while int(dut.qspi_ce_n_o.value) != ce:
        await ValueChange(dut.qspi_ce_n_o)
    errs, seen, k = [], [], 0
    n = len(head) + n_dummy + len(tail)
    while True:
        rise, cev = RisingEdge(dut.qspi_sck_o), ValueChange(dut.qspi_ce_n_o)
        fired = await First(rise, cev)
        await Timer(1, unit="ps")
        if int(dut.qspi_ce_n_o.value) != ce:
            break
        if fired is not rise:
            continue
        driving = k < len(head) or k >= len(head) + n_dummy
        oe = int(dut.qspi_sio_oe.value)
        want_oe = (0b1111 if driving else 0) if quad else (0b1101 if driving else 0b1100)
        if oe != want_oe:
            errs.append(f"SCK {k}: OE 0b{oe:04b}, want 0b{want_oe:04b}")
        if driving:
            seen.append(int(dut.qspi_sio_o.value) & ((1 << w) - 1))
        k += 1
    if k != n:
        errs.append(f"{k} SCK rising edges while selected, want {n}")
    if seen != head + tail:
        errs.append(f"sent {seen}, want {head + tail}")
    return errs


def start(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def test_cmd_phase_cross(dut):
    """Section 1a, first line: 128 bins, each run or refused per the model."""
    start(dut)
    await reset_dut(dut)
    rng = random.Random(4)
    cov = Cross("cmd", quad=[0, 1], target=[0, 1], addr_en=[0, 1], data_en=[0, 1],
                dir=["wr", "rd"], dummy=[0, 1, 8, 255])
    outcome = Cross("outcome", ran=["ran", "refused"])
    for quad, target, addr_en, data_en, read, dummy in itertools.product(
            (0, 1), (0, 1), (0, 1), (0, 1), (0, 1), (0, 1, 8, 255)):
        opcode = rng.choice([o for o in range(256) if o not in AVOID])
        ctrl = (CTRL_QUAD_MODE if quad else 0) | CTRL_FLASH_WRITE_EN
        res = await run_cmd(dut, rng, ctrl=ctrl, target=target, addr_en=bool(addr_en),
                            data_en=bool(data_en), read=bool(read), dummy=dummy, opcode=opcode,
                            address=rng.getrandbits(23))
        cov.sample(quad=quad, target=target, addr_en=addr_en, data_en=data_en,
                   dir="rd" if read else "wr", dummy=dummy)
        outcome.sample(ran=res)
    dut._log.info(cov.report())
    dut._log.info(outcome.report())
    cov.check()
    outcome.check()


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def test_mode_clkdiv_cross(dut):
    """Section 1a, second line: SPI mode 0/3 x CLKDIV 0/1/255, a NOR read
    (address, 8 dummy cycles, data) in each, single-bit and quad."""
    start(dut)
    await reset_dut(dut)
    rng = random.Random(5)
    cov = Cross("mode_clkdiv", mode=[0, 3], clkdiv=[0, 1, 255], quad=[0, 1])
    for mode, clkdiv, quad in itertools.product((0, 3), (0, 1, 255), (0, 1)):
        ctrl = ((CTRL_CPHA | CTRL_CPOL) if mode == 3 else 0) | (clkdiv << CTRL_CLKDIV_SHIFT)
        ctrl |= CTRL_QUAD_MODE if quad else 0
        res = await run_cmd(dut, rng, ctrl=ctrl, target=1, addr_en=True, data_en=True, read=True,
                            dummy=8, opcode=0xEB if quad else 0x0B, address=rng.getrandbits(22))
        assert res == "ran"
        idle = int(dut.qspi_sck_o.value)
        assert idle == (1 if mode == 3 else 0), f"mode {mode}: SCK idles {idle}"
        cov.sample(mode=mode, clkdiv=clkdiv, quad=quad)
    dut._log.info(cov.report())
    cov.check()


@cocotb.test(timeout_time=50, timeout_unit="ms")
async def test_refusal_reasons_cross(dut):
    """Section 1a, third line: every START refusal reason, alone and in every
    combination the register map allows. A PSRAM address error and NOR
    write protection need different targets, so they never meet; BUSY masks
    the rest (only CFG_ERR), and is crossed with each of them."""
    start(dut)
    await reset_dut(dut)
    rng = random.Random(6)
    reasons = ["mode", "policy", "addr", "blocked"]
    combos = [(0, c) for c in powerset(["mode", "policy", "addr"])] + \
             [(1, c) for c in powerset(["mode", "blocked"])]
    cov = Cross("refusal", combo=[f"{'nor' if t else 'psram'}:{'+'.join(c) or 'none'}" for t, c in combos])
    busy_cov = Cross("busy", second=["none", "policy", "addr", "blocked"])

    for target, combo in combos:
        if True:
            ctrl = CTRL_QUAD_MODE | (0 if "blocked" in combo else CTRL_FLASH_WRITE_EN)
            if "mode" in combo:
                ctrl |= CTRL_CPHA                                   # SPI mode 1
            if "policy" in combo:
                ctrl |= 3 << CTRL_CLKDIV_SHIFT                      # PSRAM off CLKDIV 0
            address = rng.getrandbits(23) | ((1 << 23) if "addr" in combo else 0)
            opcode = 0x38 if target == 0 else 0x02                  # PSRAM quad write / NOR page program
            res = await run_cmd(dut, rng, ctrl=ctrl, target=target, addr_en=True, data_en=True,
                                read=False, dummy=0, opcode=opcode, address=address)
            assert res == ("refused" if combo else "ran"), f"target {target} {combo}: {res}"
            cov.sample(combo=f"{'nor' if target else 'psram'}:{'+'.join(combo) or 'none'}")

    # START while BUSY: a long NOR read keeps the engine busy.
    for second in ("none", "policy", "addr", "blocked"):
        ctrl = CTRL_QUAD_MODE | (0 if second == "blocked" else CTRL_FLASH_WRITE_EN)
        if second == "policy":
            ctrl |= 1 << CTRL_CLKDIV_SHIFT
        await write_reg(dut, REG_CTRL, ctrl)
        await write_reg(dut, REG_ADDR, (1 << 23) if second == "addr" else 0)
        await write_reg(dut, REG_STATUS, 0x7C)
        await write_reg(dut, REG_CMD, make_cmd(0xEB, start=True, read=True, data_en=True, target=1, dummy=255))
        assert (await read_reg(dut, REG_STATUS)) & STATUS_BUSY
        if second == "blocked":
            cmd2 = make_cmd(0x02, start=True, addr_en=True, data_en=True, target=1)
        else:
            cmd2 = make_cmd(0x38 if second != "none" else 0xEB, start=True, addr_en=True,
                            data_en=True, target=0 if second != "none" else 1, read=second == "none")
        await write_reg(dut, REG_CMD, cmd2)
        status = await read_reg(dut, REG_STATUS)
        assert status & ERR_FLAGS == STATUS_CFG_ERR, f"busy+{second}: STATUS {status:#x}"
        await wait_status(dut, STATUS_DONE, STATUS_DONE, max_reads=2000)
        await ClockCycles(dut.HCLK, 4)
        busy_cov.sample(second=second)
    dut._log.info(cov.report())
    dut._log.info(busy_cov.report())
    cov.check()
    busy_cov.check()


def powerset(items):
    return [c for n in range(len(items) + 1) for c in itertools.combinations(items, n)]


class EdgeCount:
    def __init__(self, dut):
        self.n = 0
        cocotb.start_soon(self._run(dut))

    async def _run(self, dut):
        while True:
            await RisingEdge(dut.HCLK)
            self.n += 1


async def at_edge(dut, edges, n):
    while edges.n < n:
        await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")


async def irq_edge(dut, edges, level):
    while int(dut.irq.value) != level:
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")
    return edges.n


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def test_w1c_meets_done(dut):
    """Section 1a, fourth line: a W1C of DONE in the cycle DONE is set loses
    to the event (the DONE is not lost); one cycle earlier the event re-sets
    it; one cycle later the clear wins. irq = DONE & IE_DONE, combinational,
    shows the cycle each lands in."""
    start(dut)
    await reset_dut(dut)
    edges = EdgeCount(dut)
    await write_reg(dut, REG_CTRL, CTRL_IE_DONE | CTRL_FLASH_WRITE_EN)
    cmd = make_cmd(0x06, start=True, target=1)                   # bare NOR opcode

    async def launch_cmd():
        n0 = edges.n
        await ahb_write(dut, REG_CMD, cmd)
        return n0

    # Event latency E: edges from launching the CMD write to DONE set.
    n0 = await launch_cmd()
    e = await irq_edge(dut, edges, 1) - n0
    # Clear latency L: edges from launching a STATUS write to DONE clear.
    await ClockCycles(dut.HCLK, 3)
    await Timer(1, unit="ps")
    m0 = edges.n
    await ahb_write(dut, REG_STATUS, STATUS_DONE)
    lat = await irq_edge(dut, edges, 0) - m0
    dut._log.info("DONE set %d edges after a CMD launch, cleared %d after a STATUS launch", e, lat)
    assert e > lat + 3, "transaction too short to aim a STATUS write into"

    cov = Cross("w1c", offset=[-1, 0, 1])
    for off in (-1, 0, 1):
        await ClockCycles(dut.HCLK, 4)
        await Timer(1, unit="ps")
        n0 = await launch_cmd()
        await at_edge(dut, edges, n0 + e - lat + off)
        await ahb_write(dut, REG_STATUS, STATUS_DONE)
        await ClockCycles(dut.HCLK, 2)
        await Timer(1, unit="ps")
        done = (await read_reg(dut, REG_STATUS)) & STATUS_DONE
        want = STATUS_DONE if off <= 0 else 0
        assert done == want, f"W1C {off:+d} cycle(s) from the DONE event: DONE={int(bool(done))}, want {int(bool(want))}"
        await write_reg(dut, REG_STATUS, STATUS_DONE)
        cov.sample(offset=off)
    dut._log.info(cov.report())
    cov.check()
