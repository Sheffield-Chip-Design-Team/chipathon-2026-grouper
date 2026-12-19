"""Peripheral firmware tests on the hardened netlist.

The ROM synthesised into the netlist boots and prints its greeting, the sw/tests
image is sent to it over the UART with the bootloader's 'W' command (there is
no backdoor into the SRAM macros at gate level), then 'B' bank-switches into it
and test_soc.py's own driver for FW_TEST scores it.

By default the image goes in over JTAG instead (GL_FW_LOAD=jtag): the debug
module's system bus access writes it to RAM at TCK = 10 MHz, about 11 us a
word, and reads it all back. Only the 'B' then goes over the UART, so the bank
switch and the UART retiming are exactly as on the bench. A UART load
(GL_FW_LOAD=uart) runs at the ROM's 19200 baud: about 1.3 s of simulated time
for a 2.5 KB image, days of wall clock on this netlist; GL_FW_VERIFY=1 also
reads every chunk back, roughly doubling that.

Top level is the gl_fw_top wrapper that run_chip_core_gl.py --fw generates.
"""

import os

import cocotb
import cocotb.simulator
import cocotb.utils
from cocotb.triggers import Timer

from hw.tb.tb_utils import bootloader
from hw.tb.top import test_soc as soc
from hw.tb.top.test_hazard3 import SBADDRESS0, SBCS, SBDATA0, Jtag

ROM_BAUD = 19200            # compiled into the netlist's ROM
BOOT_TIMEOUT_MS = 20


def bit_ps(baud):
    # Round to a whole number of simulator steps, twice over so the monitor's
    # half-bit wait is whole too: Icarus here runs at 1 ps, but Verilator (the
    # RTL boot_gl target) at 100 ps, and 1/19200 s is not a multiple of that.
    step_ps = round(10 ** (cocotb.simulator.get_precision() + 12)) * 2
    return max(1, round(1e12 / baud / step_ps)) * step_ps


def set_baud(baud, tx=True, rx=True):
    """Retime the TB's UART: tx is the monitor on the DUT's uart_tx, rx the
    driver on its uart_rx."""
    period = bit_ps(baud)
    if tx:
        soc.TX_BIT_PS = period
    if rx:
        soc.RX_BIT_PS = period
    soc.log.info("TB baud%s -> %d (bit period %d ps) @%.1f ns",
                 "" if tx and rx else " (tx)" if tx else " (rx)", baud, period,
                 cocotb.utils.get_sim_time("ns"))


async def jtag_load(dut, image="firmware.bin", addr=bootloader.RAM_BASE):
    """Write the image to RAM through the debug module's system bus access,
    with address auto-increment, then read it all back the same way."""
    words = bootloader.image_words(image)
    bootloader.check_image(words, addr)
    jtag = Jtag(dut)
    jtag.half_ns = int(os.environ.get("GL_FW_JTAG_HALF_NS", "50"))   # TCK 10 MHz
    jtag.idle = int(os.environ.get("GL_FW_JTAG_IDLE", "20"))
    await jtag.open_dm()
    soc.log.info("JTAG load: %d words to %#x @%.1f ns", len(words), addr,
                 cocotb.utils.get_sim_time("ns"))
    await jtag.dmi(SBCS, (2 << 17) | (1 << 16), write=True)            # 32-bit, autoincrement
    await jtag.dmi(SBADDRESS0, addr, write=True)
    for w in words:
        await jtag.dmi(SBDATA0, w, write=True)
    await jtag.dmi(SBCS, (1 << 20) | (2 << 17) | (1 << 16) | (1 << 15), write=True)
    await jtag.dmi(SBADDRESS0, addr, write=True)        # readonaddr: first read starts
    for i, w in enumerate(words):
        if i == len(words) - 1:                         # no read past the image
            await jtag.dmi(SBCS, (2 << 17) | (1 << 16), write=True)
        got = await jtag.dmi(SBDATA0)                   # readondata: next read starts
        assert got == w, f"JTAG read-back word {i} at {addr + 4 * i:#x}: {got:#x}, wrote {w:#x}"
    sbcs = await jtag.dmi(SBCS)
    assert (sbcs >> 12) & 7 == 0 and not (sbcs >> 22) & 1, f"sbcs {sbcs:#x}: system bus error"
    await jtag.dmi(SBCS, 0, write=True)
    soc.log.info("JTAG load: %d words written and read back @%.1f ns", len(words),
                 cocotb.utils.get_sim_time("ns"))


@cocotb.test()
async def test_firmware(dut):
    name = os.environ["FW_TEST"]
    fast_baud = soc.TX_BAUD          # from the firmware build's uart_baud.txt
    verify = os.environ.get("GL_FW_VERIFY", "0") == "1"

    set_baud(ROM_BAUD)
    dut.jtag_tck.value = 0          # JTAG idle until the load
    dut.jtag_tms.value = 1
    dut.jtag_tdi.value = 1

    async def tck_in_reset():
        # The TAP is reset by the SoC reset, which reset_controller holds past
        # the pad's release. In silicon that async reset is level sensitive; in
        # simulation the TCK-domain flops need a TCK edge while it is low, because
        # it never falls from its initial 0 (as test_hazard3.boot()). Without
        # these edges every DMI access returns busy.
        for _ in range(8):
            dut.jtag_tck.value = 1
            await Timer(50, unit="ns")
            dut.jtag_tck.value = 0
            await Timer(50, unit="ns")

    cocotb.start_soon(tck_in_reset())
    pads, uart = await soc.bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=BOOT_TIMEOUT_MS)

    if os.environ.get("GL_FW_LOAD", "jtag") == "jtag":
        await jtag_load(dut)
    else:
        await soc.load_firmware(dut, uart, verify=verify)
    # Diagnostics for the garbled first line after the switch: raw uart_tx
    # edges (when the image really starts sending) and every byte the monitor
    # decodes, with the bit periods it sampled at.
    soc.trace_uart_tx_edges(dut, count=60)
    uart.trace = True
    # The monitor goes to the image's rate as soon as the DUT has sampled the
    # 'B' stop bit, not after it: the image starts transmitting before the TB
    # finishes sending that bit (job 10384), and a monitor still at 19200 read
    # the first line as "5E\xf5%9 gpio_regs" with framing errors.
    await soc.bootloader_boot(dut, on_sampled=lambda: set_baud(fast_baud, rx=False))
    set_baud(fast_baud, tx=False)

    # Start the driver now, not after TEST_BEGIN: spi_m and reset_inflight
    # talk to the PSRAM model straight after printing that line, before the
    # monitor has the whole line, and a model started late joins mid-command
    # (it decoded Reset Enable + Reset as opcode 0x50). test_soc's own tests
    # call score_firmware() straight after boot for the same reason.
    scoring = cocotb.start_soon(soc.score_firmware(dut, pads, uart))

    await uart.wait_for("TEST_BEGIN", timeout_ms=BOOT_TIMEOUT_MS)
    uart.trace = False
    assert uart.framing_errors == 0, (
        f"{uart.framing_errors} UART framing error(s) after the bank switch")
    await scoring
