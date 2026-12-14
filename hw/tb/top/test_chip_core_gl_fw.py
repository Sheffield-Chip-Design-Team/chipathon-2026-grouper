"""Peripheral firmware tests on the hardened netlist.

The ROM synthesised into the netlist boots and prints its greeting, the sw/tests
image is loaded straight into the SRAM models (sending it over the UART would
take hours of wall clock at gate level), then 'B' bank-switches into it and
test_soc.py's own driver for FW_TEST scores it.

Top level is the gl_fw_top wrapper that run_chip_core_gl.py --fw generates.
"""

import os

import cocotb
from cocotb.triggers import ClockCycles

from hw.tb.tb_utils import bootloader
from hw.tb.top import test_soc as soc

ROM_BAUD = 19200            # compiled into the netlist's ROM
BOOT_TIMEOUT_MS = 20


def set_baud(baud):
    soc.TX_BIT_PS = soc.RX_BIT_PS = round(1e12 / baud)


def write_ram_lanes(image="firmware.bin"):
    words = bootloader.image_words(image)
    bootloader.check_image(words, bootloader.RAM_BASE)
    words += [0] * (bootloader.RAM_SIZE // 4 - len(words))
    # Macro k holds byte lane k % 4 of bank k // 4; a bank is 1024 words.
    for k in range(8):
        bank, lane = divmod(k, 4)
        with open(f"ram_lane{k}.hex", "w") as out:
            out.writelines(f"{(w >> (8 * lane)) & 0xFF:02x}\n"
                           for w in words[bank * 1024:(bank + 1) * 1024])


@cocotb.test()
async def test_firmware(dut):
    name = os.environ["FW_TEST"]
    fast_baud = soc.TX_BAUD          # from the firmware build's uart_baud.txt
    write_ram_lanes()

    set_baud(ROM_BAUD)
    dut.ram_load.value = 0
    pads, uart = await soc.bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=BOOT_TIMEOUT_MS)

    dut.ram_load.value = 1
    await ClockCycles(dut.clk, 2)
    await soc.bootloader_boot(dut)
    set_baud(fast_baud)

    await uart.wait_for("TEST_BEGIN", timeout_ms=BOOT_TIMEOUT_MS)
    await soc.score_firmware(dut, pads, uart)
