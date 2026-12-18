"""Directed tests of io_ss, the pad mux between GPIO and the alternate
functions (SPI slave on pads 0-3 and 15, SPI master on 4-7, QSPI on 8-14).

V-GPIO-COV-001: every pad x ALTSEL x GPIO_OE, with the alternate-function
outputs and enables driven both ways, against a reference model of the pin
assignment; GPIO-only pads in alternate mode must park as inputs (out 0,
oe 0). V-GPIO-CHK-004: a peripheral input pad left in GPIO mode presents 0 to
the peripheral, whatever the pad does.
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

from hw.tb.tb_utils.ahb_utils import ahb_write
from hw.tb.tb_utils.coverage import Cross

NUM_GPIO = 20
REG_OUT, REG_OE, REG_ALTSEL = 0x00, 0x08, 0x0C

# pad -> (peripheral output port, bit or None, enable: "1" | ("qspi_sio_oe", bit))
OUT_MAP = {
    3: ("spi_s_miso_o", None, ("spi_s_miso_oe", 0)), 15: ("spi_s_attn_o", None, "1"),
    4: ("spi_m_ss_o", None, "1"), 5: ("spi_m_sck_o", None, "1"), 6: ("spi_m_mosi_o", None, "1"),
    8: ("qspi_sck_o", None, "1"), 9: ("qspi_ce_n_o", 0, "1"), 10: ("qspi_ce_n_o", 1, "1"),
    11: ("qspi_sio_o", 0, ("qspi_sio_oe", 0)), 12: ("qspi_sio_o", 1, ("qspi_sio_oe", 1)),
    13: ("qspi_sio_o", 2, ("qspi_sio_oe", 2)), 14: ("qspi_sio_o", 3, ("qspi_sio_oe", 3)),
}
# pad -> (peripheral input port, bit or None)
IN_MAP = {0: ("spi_s_ss_i", None), 1: ("spi_s_sck_i", None), 2: ("spi_s_mosi_i", None),
          7: ("spi_m_miso_i", None), 11: ("qspi_sio_i", 0), 12: ("qspi_sio_i", 1),
          13: ("qspi_sio_i", 2), 14: ("qspi_sio_i", 3)}
PERIPH_OUT = ["spi_m_ss_o", "spi_m_sck_o", "spi_m_mosi_o", "qspi_sck_o",
              "spi_s_miso_o", "spi_s_miso_oe", "spi_s_attn_o"]
PERIPH_BUS = {"qspi_ce_n_o": 2, "qspi_sio_o": 4, "qspi_sio_oe": 4}


def bit(v, i):
    return (v >> i) & 1


async def setup(dut):
    cocotb.start_soon(Clock(dut.HCLK, 10, unit="ns").start())
    for name in ("HSEL", "HTRANS", "HWRITE", "HADDR", "HWDATA", "HSIZE", "HBURST",
                 "HMASTLOCK", "HPROT", "gpio_in"):
        getattr(dut, name).value = 0
    dut.HREADYIN.value = 1
    for name in PERIPH_OUT:
        getattr(dut, name).value = 0
    for name in PERIPH_BUS:
        getattr(dut, name).value = 0
    dut.HRESETn.value = 0
    await ClockCycles(dut.HCLK, 3)
    dut.HRESETn.value = 1
    await ClockCycles(dut.HCLK, 2)


def drive_periph(dut, rng):
    vals = {n: rng.getrandbits(1) for n in PERIPH_OUT}
    vals.update({n: rng.getrandbits(w) for n, w in PERIPH_BUS.items()})
    for n, v in vals.items():
        getattr(dut, n).value = v
    return vals


def expect_pad(pad, altsel, oe_reg, out_reg, periph):
    """Reference model: (gpio_out, gpio_oe) for one pad."""
    if not altsel:
        return out_reg, oe_reg
    if pad not in OUT_MAP:
        return 0, 0                      # input-only or no alternate function
    port, b, en = OUT_MAP[pad]
    o = periph[port] if b is None else bit(periph[port], b)
    e = 1 if en == "1" else bit(periph[en[0]], en[1])
    return o, e


@cocotb.test()
async def test_pad_mux_cross(dut):
    """V-GPIO-COV-001: pad x ALTSEL x GPIO_OE x GPIO_OUT, alternate outputs random."""
    await setup(dut)
    rng = random.Random(20261217)
    cross = Cross("io_ss pad mux", pad=range(NUM_GPIO), altsel=(0, 1), oe=(0, 1), out=(0, 1))
    for trial in range(48):
        altsel = rng.getrandbits(NUM_GPIO) if trial >= 4 else [0, (1 << NUM_GPIO) - 1][trial % 2]
        oe = rng.getrandbits(NUM_GPIO) if trial >= 4 else [0, (1 << NUM_GPIO) - 1][trial // 2]
        out = rng.getrandbits(NUM_GPIO)
        await ahb_write(dut, REG_ALTSEL, altsel)
        await ahb_write(dut, REG_OE, oe)
        await ahb_write(dut, REG_OUT, out)
        for _ in range(4):
            periph = drive_periph(dut, rng)
            await FallingEdge(dut.HCLK)
            got_o, got_e = int(dut.gpio_out.value), int(dut.gpio_oe.value)
            for p in range(NUM_GPIO):
                exp = expect_pad(p, bit(altsel, p), bit(oe, p), bit(out, p), periph)
                got = (bit(got_o, p), bit(got_e, p))
                assert got == exp, (
                    f"pad {p}, ALTSEL {bit(altsel, p)}, OE {bit(oe, p)}, OUT {bit(out, p)}: "
                    f"(out, oe) = {got}, expected {exp}"
                )
                cross.sample(pad=p, altsel=bit(altsel, p), oe=bit(oe, p), out=bit(out, p))
    cross.check()


@cocotb.test()
async def test_input_pads_gated_in_gpio_mode(dut):
    """V-GPIO-CHK-004: MISO and SIO0-3 read 0 at the peripheral when their pad
    is in GPIO mode, and the pad value in alternate mode. Every other pad's
    input never reaches a peripheral."""
    await setup(dut)
    rng = random.Random(7)
    seen = Cross("io_ss input gating", pad=sorted(IN_MAP), altsel=(0, 1), pad_in=(0, 1))
    for trial in range(40):
        altsel = rng.getrandbits(NUM_GPIO)
        await ahb_write(dut, REG_ALTSEL, altsel)
        await FallingEdge(dut.HCLK)                  # the write lands on the edge after
        for _ in range(4):
            gin = rng.getrandbits(NUM_GPIO)
            dut.gpio_in.value = gin
            await Timer(1, unit="ns")                # combinational path
            for p, (port, b) in IN_MAP.items():
                v = int(getattr(dut, port).value)
                got = v if b is None else bit(v, b)
                exp = bit(gin, p) & bit(altsel, p)
                assert got == exp, (
                    f"pad {p} -> {port}: {got} with pad {bit(gin, p)}, ALTSEL {bit(altsel, p)}"
                )
                seen.sample(pad=p, altsel=bit(altsel, p), pad_in=bit(gin, p))
            await FallingEdge(dut.HCLK)
    seen.check()


# Pad-control registers: offset -> the io_ss output each one drives.
CTRL_REGS = {0x10: None, 0x14: "gpio_sync_en_n", 0x18: "gpio_ie", 0x1C: "gpio_pu",
             0x20: "gpio_pd", 0x24: "gpio_cs", 0x28: "gpio_sl"}
REG_IN, REG_RO_MASK = 0x04, 0x10
ALL_REGS = [REG_OUT, REG_IN, REG_OE, REG_ALTSEL] + sorted(CTRL_REGS)
MASK = (1 << NUM_GPIO) - 1


@cocotb.test()
async def test_registers_through_io_ss(dut):
    """The register block as io_ss wires it: every register resets to 0 and
    reads back what was written; each pad-control register reaches its pin;
    byte and halfword writes touch only their lanes; RO_MASK holds GPIO_OUT
    bits; GPIO_IN reads the pads; a write to GPIO_IN or a reserved offset is
    an ERROR and changes nothing; a reserved offset reads 0 with OKAY."""
    from hw.tb.tb_utils.ahb_utils import ahb_read, HSIZE_BYTE, HSIZE_HALF
    await setup(dut)
    rng = random.Random(1217)

    for reg in ALL_REGS:
        if reg == REG_IN:
            continue
        val, resp = await ahb_read(dut, reg)
        assert (val, resp) == (0, 0), f"reset value of {reg:#04x}: {val:#x} (HRESP {resp})"

    model = {r: 0 for r in ALL_REGS if r != REG_IN}
    lanes = Cross("io_ss register lanes", reg=sorted(model), size=("byte", "half", "word"))
    plan = [(r, z) for r in sorted(model) for z in ("byte", "half", "word")] * 2
    rng.shuffle(plan)
    for reg, size in plan:
        data = rng.getrandbits(32)
        if size == "word":
            addr, hsize, wmask = reg, 2, 0xFFFF_FFFF
        elif size == "half":
            off = rng.choice((0, 2))
            addr, hsize, wmask = reg + off, HSIZE_HALF, 0xFFFF << (8 * off)
        else:
            off = rng.randrange(4)
            addr, hsize, wmask = reg + off, HSIZE_BYTE, 0xFF << (8 * off)
        resp = await ahb_write(dut, addr, data, size=hsize)
        assert resp == 0, f"write to {addr:#04x} errored"
        new = ((data & wmask) | (model[reg] & ~wmask)) & MASK
        if reg == REG_OUT:
            ro = model[REG_RO_MASK]
            new = (new & ~ro) | (model[REG_OUT] & ro)
        model[reg] = new
        lanes.sample(reg=reg, size=size)
        await FallingEdge(dut.HCLK)
        for r, exp in model.items():
            got, resp = await ahb_read(dut, r)
            assert (got, resp) == (exp, 0), (
                f"after a {size} write of {data:#010x} to {addr:#04x}: "
                f"reg {r:#04x} reads {got:#x} (HRESP {resp}), expected {exp:#x}")
        for r, pin in CTRL_REGS.items():
            if pin is not None:
                assert int(getattr(dut, pin).value) == model[r], (
                    f"{pin} = {int(getattr(dut, pin).value):#x}, register {r:#04x} holds {model[r]:#x}")
    lanes.check()

    for _ in range(8):
        gin = rng.getrandbits(NUM_GPIO)
        dut.gpio_in.value = gin
        got, resp = await ahb_read(dut, REG_IN)
        assert (got, resp) == (gin, 0), f"GPIO_IN read {got:#x}, pads {gin:#x}"

    for addr in (REG_IN, 0x38, 0x3C):
        before = {r: (await ahb_read(dut, r))[0] for r in model}
        resp = await ahb_write(dut, addr, 0xFFFF_FFFF)
        assert resp == 1, f"write to {addr:#04x} did not ERROR"
        after = {r: (await ahb_read(dut, r))[0] for r in model}
        assert after == before, f"ERROR write to {addr:#04x} changed a register"
        if addr != REG_IN:
            got, resp = await ahb_read(dut, addr)
            assert (got, resp) == (0, 0), f"reserved {addr:#04x} reads {got:#x} (HRESP {resp})"


@cocotb.test()
async def test_edge_interrupts_through_io_ss(dut):
    """Pads 16-19 reach `gpio_irq` in GPIO and in alternate mode; no other pad does."""
    from hw.tb.tb_utils.ahb_utils import ahb_read
    EN, POL, STATUS, PADS = 0x2C, 0x30, 0x34, 0xF_0000
    await setup(dut)
    rng = random.Random(1812)

    async def wr(reg, v):
        assert await ahb_write(dut, reg, v) == 0, f"write to {reg:#04x} errored"
        await FallingEdge(dut.HCLK)

    async def pads(v):
        dut.gpio_in.value = v
        await ClockCycles(dut.HCLK, 3)

    for altsel in (0, MASK):
        await wr(REG_ALTSEL, altsel)
        for _ in range(12):
            pol, en, first, then = (rng.getrandbits(NUM_GPIO) for _ in range(4))
            await wr(EN, en)
            await wr(POL, pol)
            assert (await ahb_read(dut, EN))[0] == en & PADS
            assert (await ahb_read(dut, POL))[0] == pol & PADS
            await pads(first)
            await wr(STATUS, MASK)
            assert (await ahb_read(dut, STATUS))[0] == 0
            await pads(then)
            flags = ((first & ~then & pol) | (~first & then & ~pol)) & PADS
            assert (await ahb_read(dut, STATUS))[0] == flags, f"flags for {first:#x} -> {then:#x}"
            assert int(dut.gpio_irq.value) == bool(flags & en), f"irq for flags {flags:#x}, en {en:#x}"
            await wr(STATUS, flags)
            await ClockCycles(dut.HCLK, 1)
            assert int(dut.gpio_irq.value) == 0, "irq after clearing"
