"""Directed tests of hw/rtl/common/reset_controller.sv (V-CRG-CHK-002).

The controller holds reset across a gated-clock sequence, each step
2**CTR_WIDTH = 8 clk_i cycles long:

    reset asserted, clock off  ->  reset asserted, clock on  ->
    reset asserted, clock off  ->  reset released, clock off ->  run

Every cycle is sampled just after the clk_i rising edge: rst_n_o, and whether
clk_o rose with it. The trace is then compressed into runs of
(rst_n_o, clock on) and compared against that sequence.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Edge, RisingEdge, Timer

CLK_NS = 10
STEP = 8                      # 2**CTR_WIDTH


async def trace(dut, cycles):
    out = []
    for _ in range(cycles):
        await RisingEdge(dut.clk_i)
        await Timer(1, unit="ns")
        out.append((int(dut.rst_n_o.value), int(dut.clk_o.value)))
    return out


def runs(samples):
    out = []
    for s in samples:
        if out and out[-1][0] == s:
            out[-1][1] += 1
        else:
            out.append([s, 1])
    return [(s, n) for s, n in out]


def check_sequence(r, what):
    """r: runs from a point where reset is asserted with the clock off.

    The state machine and rst_n_o step every STEP cycles. clk_o follows the
    registered enable one clk_i cycle later, through the clock gate's latch
    (the enable set on edge T opens the high phase after T). So in samples:
    the clock is on for STEP cycles; the last clk_o edge comes STEP cycles
    before the reset is released (seen as STEP - 1 quiet samples with reset
    still asserted); and the first running clk_o edge comes STEP + 1 cycles
    after the release. Those two figures are what the SDC's reset multicycle
    (-setup 8 -hold 7, grouper_chip_core.sdc) depends on.
    """
    shape = [s for s, _ in r]
    assert shape[:5] == [(0, 0), (0, 1), (0, 0), (1, 0), (1, 1)], f"{what}: sequence {r[:6]}"
    lengths = [n for _, n in r[1:4]]
    assert lengths == [STEP, STEP - 1, STEP + 1], (
        f"{what}: clock on {lengths[0]}, quiet before release {lengths[1]}, released before "
        f"run {lengths[2]} clk_i cycles; expected {STEP}, {STEP - 1}, {STEP + 1} ({r[:6]})"
    )
    assert r[0][1] >= STEP, f"{what}: first step only {r[0][1]} cycles"


async def glitch_monitor(dut, errors):
    """clk_o may only change together with clk_i: a gated clock, no glitches."""
    while True:
        await Edge(dut.clk_o)
        if int(dut.clk_o.value) != int(dut.clk_i.value):
            errors.append(cocotb.utils.get_sim_time(unit="ns"))


async def start(dut):
    cocotb.start_soon(Clock(dut.clk_i, CLK_NS, unit="ns").start())
    dut.rst_request.value = 0
    dut.rst_n_i.value = 0
    await ClockCycles(dut.clk_i, 3)
    errors = []
    cocotb.start_soon(glitch_monitor(dut, errors))
    return errors


@cocotb.test()
async def test_power_on_sequence(dut):
    """Reset release runs the four steps, eight clocks each, then runs."""
    errors = await start(dut)
    assert int(dut.rst_n_o.value) == 0 and int(dut.clk_o.value) == 0, "outputs during rst_n_i"
    await Timer(3, unit="ns")
    dut.rst_n_i.value = 1
    r = runs(await trace(dut, 80))
    check_sequence(r, "power-on")
    assert r[4][1] >= 20, f"did not stay in run: {r}"
    assert not errors, f"clk_o glitched at {errors[:4]} ns"


@cocotb.test()
async def test_reset_mid_sequence_restarts(dut):
    """rst_n_i reasserted in any step forces reset and the clock off at once
    (asynchronously), and its release restarts the whole sequence."""
    errors = await start(dut)
    for step_cycles in (4, 12, 20, 28, 40):      # inside each step, and in run
        dut.rst_n_i.value = 1
        await ClockCycles(dut.clk_i, step_cycles)
        await Timer(3, unit="ns")                # mid-cycle: asynchronous
        dut.rst_n_i.value = 0
        await Timer(1, unit="ns")
        assert int(dut.rst_n_o.value) == 0, f"at {step_cycles}: rst_n_o not forced low"
        await ClockCycles(dut.clk_i, 3)
        assert int(dut.clk_o.value) == 0, f"at {step_cycles}: clock still running in reset"
        await Timer(3, unit="ns")
        dut.rst_n_i.value = 1
        r = runs(await trace(dut, 60))
        check_sequence(r, f"restart from cycle {step_cycles}")
        dut.rst_n_i.value = 0
        await ClockCycles(dut.clk_i, 3)
    assert not errors, f"clk_o glitched at {errors[:4]} ns"


@cocotb.test()
async def test_rst_request_reruns_sequence(dut):
    """A rst_request in run goes back through the whole sequence (the SoC
    ties it low; the block still has to honour it)."""
    errors = await start(dut)
    dut.rst_n_i.value = 1
    await ClockCycles(dut.clk_i, 60)
    assert int(dut.rst_n_o.value) == 1, "not in run"
    dut.rst_request.value = 1
    await RisingEdge(dut.clk_i)
    dut.rst_request.value = 0
    samples = await trace(dut, 80)
    first_reset = next(i for i, s in enumerate(samples) if s[0] == 0)
    r = runs(samples[first_reset:])
    check_sequence(r, "rst_request")
    assert not errors, f"clk_o glitched at {errors[:4]} ns"
