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

from hw.tb.tb_utils import bootloader
from hw.tb.top import test_soc as soc

ROM_BAUD = 19200            # compiled into the netlist's ROM
BOOT_TIMEOUT_MS = 20


def set_baud(baud):
    soc.TX_BIT_PS = soc.RX_BIT_PS = round(1e12 / baud)


@cocotb.test()
async def test_firmware(dut):
    name = os.environ["FW_TEST"]
    fast_baud = soc.TX_BAUD          # from the firmware build's uart_baud.txt
    verify = os.environ.get("GL_FW_VERIFY", "0") == "1"

    set_baud(ROM_BAUD)
    pads, uart = await soc.bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=BOOT_TIMEOUT_MS)

    await soc.load_firmware(dut, uart, verify=verify)
    await soc.bootloader_boot(dut)
    set_baud(fast_baud)

    # Wait for the test name, not "TEST_BEGIN": the first characters after the
    # bank switch arrive with a framing error and come out garbled (job 10254:
    # "5E\xf5%9 gpio_regs"), though the image runs and passes.
    await uart.wait_for(name, timeout_ms=BOOT_TIMEOUT_MS)
    await soc.score_firmware(dut, pads, uart)
