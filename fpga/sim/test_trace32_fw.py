"""One sw/tests firmware on the trace32 build, on the board's fixture A, B or C.

FW_TEST names the test. The image goes straight into the block RAMs (over the
UART it would take a second of simulated time), then 'B' starts it, and this
plays the host as sw/bringup/run_bench.py does. SW12 (fixture B: the SPI master
wired to the slave, ATTN to pad 16) is up for the loop tests. SW10 (fixture C: the
QSPI Pmod's PSRAM in header JC) is up for the SPI master tests.

    FW_TEST=spi_s_loop HZ_BIT_NS=52000 FUSESOC_REPO_ROOT=$PWD PYTHONPATH=$PWD \\
        fusesoc run --no-export --target=trace32_fw sharc:fpga:grouper_nexys4ddr
"""
import os

import cocotb
from cocotb._bridge import bridge, resume
from cocotb.clock import Clock
from cocotb.triggers import Edge, Timer

from fpga.sw import fpga_mem
from hw.tb.models.aps6404l import APS6404L
from hw.tb.tb_utils import bootloader
from sw.bringup import spi_host as spi_host_py
from hw.tb.top.test_hazard3 import BIT_NS, CLK_NS, uart_listen, uart_tx

FW_TEST = os.environ.get("FW_TEST", "hello_world")
LOOP = {"spi_s_loop", "irq_sources"}
SPI_MEM = {"spi_m", "reset_inflight"}


async def psram(dut, device):
    """The Pmod's PSRAM A on JC's wires: samples on SCK rising, drives on SCK falling."""
    async def sck():
        while True:
            await Edge(dut.jc_sck)
            if int(dut.jc_cs.value):
                continue
            if int(dut.jc_sck.value):
                device.feed_bit(int(dut.jc_mosi.value))
            else:
                dut.jc_miso.value = device.miso

    cocotb.start_soon(sck())
    while True:
        await Edge(dut.jc_cs)
        if int(dut.jc_cs.value):
            device.cs_high()


async def others_stay_high(dut):
    await Edge(dut.jc_cs_other)
    raise AssertionError("the flash or PSRAM B on JC was selected")


async def spi_host(dut, wait_for):
    """The Pi's own code (sw/bringup/spi_host.py) against the slave on JA, at clk/10."""
    async def xfer(data):
        half, got = 500, []                       # 1 MHz SCK at a 10 MHz clock
        dut.ext_ss.value = 0
        await Timer(half, "ns")
        for byte in data:
            value = 0
            for i in range(7, -1, -1):
                dut.ext_mosi.value = (byte >> i) & 1
                await Timer(half, "ns")
                dut.ext_sck.value = 1
                value = value << 1 | int(dut.ext_miso.value)
                await Timer(half, "ns")
                dut.ext_sck.value = 0
            got.append(value)
        await Timer(half, "ns")
        dut.ext_ss.value = 1
        await Timer(5, "us")
        return got

    async def wait_attn(level):
        for _ in range(1000):
            if int(dut.ext_attn.value) == level:
                return True
            await Timer(1, "us")
        return False

    await wait_for(b"SPI SLAVE READY")
    count = await bridge(spi_host_py.run)(resume(xfer), resume(wait_attn), 50)
    assert not any(count.values()), count
    await wait_for(b"bell 1: writes=50 reads=50 overwritten=0 refused=0")
    dut._log.info("spi_host: 50 exchanges clean")


@cocotb.test()
async def firmware(dut):
    for sig in (dut.jtag_tck, dut.gpio_in, dut.btnl, dut.ext_sck, dut.ext_mosi, dut.jc_miso):
        sig.value = 0
    dut.jtag_tms.value = dut.jtag_tdi.value = dut.uart_rx.value = 1
    dut.loop.value = FW_TEST in LOOP
    dut.spi_ext.value = FW_TEST == "spi_s_host"
    dut.spi_mem.value = FW_TEST in SPI_MEM
    dut.ext_ss.value = 1
    dut.async_rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    out = []
    await Timer(1, "us")
    device = APS6404L()
    if FW_TEST in SPI_MEM:
        cocotb.start_soon(psram(dut, device))
        cocotb.start_soon(others_stay_high(dut))
    cocotb.start_soon(uart_listen(dut, out))
    dut.async_rst_n.value = 1

    async def wait_for(text, ms=400):
        for _ in range(ms * 10):
            if text in bytes(out):
                return
            await Timer(100, "us")
        raise AssertionError(f"no {text!r}; got {bytes(out)!r}")

    await wait_for(b"hi\n")
    ram = dut.u_board.u_soc.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram
    image = fpga_mem.load_image("firmware.bin")
    for k in range(fpga_mem.NUM_BRAMS):
        mem = ram.gen_sram[k].u_wrapper.u_sram_macro.u_ramb18.mem
        for e, b in enumerate(fpga_mem.lane_bytes(image, k)):
            mem[e].value = b
    await Timer(1, "us")
    await uart_tx(dut, bootloader.frame_boot())

    if FW_TEST == "spi_s_host":
        await spi_host(dut, wait_for)
        return
    if FW_TEST == "uart_echo":
        for wait, send in ((b"TEST_BEGIN: uart_echo", b"World\n"), (b"Hello World!", b"exit\n")):
            await wait_for(wait)
            await uart_tx(dut, send)
    if FW_TEST == "irq_sources":
        await wait_for(b"irq_sources: send")
        await uart_tx(dut, b"A")
        await Timer(2 * BIT_NS, "ns")
        dut.uart_rx.value = 0                     # a break: the frame error
        await Timer(12 * BIT_NS, "ns")
        dut.uart_rx.value = 1
        await Timer(1, "ms")
        dut.btnl.value = 1                        # pad 17
    await wait_for(b"TEST_RESULT:")
    await wait_for(b"]\n")
    text = bytes(out).decode(errors="replace")
    dut._log.info("uart: %s", text)
    assert "TEST_RESULT: PASS" in text, text
    if FW_TEST in SPI_MEM:                        # it went out over JC, not only round the chip
        want = b"\xde\xad\xbe\xef" if FW_TEST == "spi_m" else b"\xaa\xbb\xcc\xdd"
        assert bytes(device.read_memory(0x012345, 4)) == want
