"""Directed tests of io_ss, the pad mux between GPIO and the alternate
functions (SPI master on pads 4-7, QSPI on 8-14; the rest have none).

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
    4: ("spi_m_ss_o", None, "1"), 5: ("spi_m_sck_o", None, "1"), 6: ("spi_m_mosi_o", None, "1"),
    8: ("qspi_sck_o", None, "1"), 9: ("qspi_ce_n_o", 0, "1"), 10: ("qspi_ce_n_o", 1, "1"),
    11: ("qspi_sio_o", 0, ("qspi_sio_oe", 0)), 12: ("qspi_sio_o", 1, ("qspi_sio_oe", 1)),
    13: ("qspi_sio_o", 2, ("qspi_sio_oe", 2)), 14: ("qspi_sio_o", 3, ("qspi_sio_oe", 3)),
}
# pad -> (peripheral input port, bit or None)
IN_MAP = {7: ("spi_m_miso_i", None), 11: ("qspi_sio_i", 0), 12: ("qspi_sio_i", 1),
          13: ("qspi_sio_i", 2), 14: ("qspi_sio_i", 3)}
PERIPH_OUT = ["spi_m_ss_o", "spi_m_sck_o", "spi_m_mosi_o", "qspi_sck_o"]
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
