"""Peripheral firmware tests on the hardened netlist.

The ROM synthesised into the netlist boots and prints its greeting, the sw/tests
image is sent to it over the UART with the bootloader's 'W' command (there is
no backdoor into the SRAM macros at gate level), then 'B' bank-switches into it
and test_soc.py's own driver for FW_TEST scores it.

The load runs at the ROM's 19200 baud: about 1.3 s of simulated time for a
2.5 KB image, which is many hours of wall clock on a netlist this size.
GL_FW_VERIFY=1 also reads every chunk back, roughly doubling that.

Top level is the gl_fw_top wrapper that run_chip_core_gl.py --fw generates.
"""

import os

import cocotb
import cocotb.simulator
import cocotb.utils

from hw.tb.tb_utils import bootloader
from hw.tb.top import test_soc as soc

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


@cocotb.test()
async def test_firmware(dut):
    name = os.environ["FW_TEST"]
    fast_baud = soc.TX_BAUD          # from the firmware build's uart_baud.txt
    verify = os.environ.get("GL_FW_VERIFY", "0") == "1"

    set_baud(ROM_BAUD)
    pads, uart = await soc.bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=BOOT_TIMEOUT_MS)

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

    await uart.wait_for("TEST_BEGIN", timeout_ms=BOOT_TIMEOUT_MS)
    uart.trace = False
    assert uart.framing_errors == 0, (
        f"{uart.framing_errors} UART framing error(s) after the bank switch")
    await soc.score_firmware(dut, pads, uart)
