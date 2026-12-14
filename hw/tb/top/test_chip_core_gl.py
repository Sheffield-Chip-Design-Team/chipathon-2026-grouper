"""Macro-level gate-level tests: the hardened grouper_soc_chip_core netlist.

Top level is grouper_soc_chip_core itself (no pads), driven through its flat
pad-facing ports. The helpers are test_soc.py's - UartMonitor, the bootloader
framing, uart_rx_send_bytes - run against an adapter that gives the netlist
the port names those helpers expect (uart_tx, async_rst_n).

What runs is the ROM that was synthesised into the netlist, i.e. the
bootloader, so the tests speak its protocol (see sw/boot/bootloader.c):
it prints "hi", echoes a newline for a ping, and reads/writes the RAM. A
write+readback goes over the AHB bus into the SRAM macros, which is the
part of the design RTL sim cannot vouch for.

Run through run_chip_core_gl.py, zero-delay by default or with an SDF.
"""

import logging
import os

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

from hw.tb.tb_utils import bootloader
from hw.tb.top import test_soc as soc

log = logging.getLogger("gl")

# Words to round-trip through the SRAM. Few on purpose: at 19200 baud a word
# costs ~2 ms of simulated time each way, and a netlist this size simulates
# slowly. Two words at distant addresses cover every byte lane and a few
# address bits.
RAM_WORDS = int(os.environ.get("GL_RAM_WORDS", "2"))
SETTLE_CYCLES = 20
# The greeting takes under 2 ms; don't simulate 200 ms of a dead netlist.
GREETING_TIMEOUT_MS = 20


class GlDut:
    """The netlist, under the port names test_soc's helpers use."""

    _ALIAS = {"uart_tx": "uart_tx_OUT", "async_rst_n": "rst_n"}

    def __init__(self, dut):
        self._dut = dut

    def __getattr__(self, name):
        return getattr(self._dut, self._ALIAS.get(name, name))


def is_resolved(handle):
    return handle.value.is_resolvable


async def bring_up(dut):
    """Clock, reset, idle inputs. Returns the UART monitor."""
    cocotb.start_soon(Clock(dut.clk, soc.CLK_PERIOD_NS, unit="ns").start())

    dut.uart_rx.value = 1
    dut.uart_tx_IN.value = 1
    for pad in range(soc.NUM_GPIO):
        getattr(dut, f"gpio_{pad}_IN").value = 0
    dut.jtag_tck.value = 0          # JTAG idle; the debug module must not see X
    dut.jtag_tms.value = 1
    dut.jtag_tdi.value = 1

    dut.rst_n.value = 1
    await Timer(1, unit="ns")
    dut.rst_n.value = 0
    await Timer(123, unit="ns")
    await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    uart = soc.UartMonitor(GlDut(dut))
    uart.start()
    return uart


@cocotb.test()
async def test_reset_pad_controls(dut):
    """Out of reset the constant pad controls are what the integration DEF needs."""
    await bring_up(dut)
    for _ in range(SETTLE_CYCLES):
        await RisingEdge(dut.clk)

    expected = {
        "uart_tx_OE": 1, "uart_tx_IE": 0, "uart_tx_CS": 0, "uart_tx_SL": 0,
        "uart_tx_PU": 0, "uart_tx_PD": 0, "uart_tx_PDRV0": 0, "uart_tx_PDRV1": 0,
        "clk_PU": 0, "clk_PD": 0, "rst_n_PU": 0, "rst_n_PD": 0,
        "uart_rx_PU": 0, "uart_rx_PD": 0,
        "jtag_tck_PU": 0, "jtag_tck_PD": 1, "jtag_tms_PU": 1, "jtag_tms_PD": 0,
        "jtag_tdi_PU": 1, "jtag_tdi_PD": 0, "jtag_tdo_OE": 1, "jtag_tdo_IE": 0,
    }
    for pad in range(soc.NUM_GPIO):
        expected[f"gpio_{pad}_PDRV0"] = 0
        expected[f"gpio_{pad}_PDRV1"] = 0

    bad = []
    for name, want in expected.items():
        handle = getattr(dut, name)
        if not is_resolved(handle) or int(handle.value) != want:
            bad.append(f"{name}={handle.value} (want {want})")
    assert not bad, "pad controls wrong after reset: " + ", ".join(bad)

    # The line must be idle-high, not X, or the UART monitor sees garbage.
    assert is_resolved(dut.uart_tx_OUT) and int(dut.uart_tx_OUT.value) == 1, \
        f"uart_tx_OUT not idle high after reset: {dut.uart_tx_OUT.value}"


@cocotb.test()
async def test_boot_greeting(dut):
    """The ROM bootloader comes out of reset and prints its greeting."""
    uart = await bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=GREETING_TIMEOUT_MS)


@cocotb.test()
async def test_ram_roundtrip(dut):
    """Write words through the bootloader and read them back from the SRAM macros."""
    uart = await bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=GREETING_TIMEOUT_MS)

    words = [0xA5C3_1E87 ^ (i * 0x0101_0101) for i in range(RAM_WORDS)]
    listed = " ".join(f"{w:08x}" for w in words)
    frame = bootloader.frame_write(bootloader.RAM_BASE, words)
    log.info("uart_rx <= write command: %s", frame.hex(" "))
    await soc.bootloader_write(GlDut(dut), uart, bootloader.RAM_BASE, words, verify=False)
    log.info("sent; reading back %d words from %#010x", len(words), bootloader.RAM_BASE)

    uart.drain_bytes()
    with uart.binary_mode():
        await soc.uart_rx_send_bytes(GlDut(dut), bootloader.frame_read(bootloader.RAM_BASE, len(words)))
        raw = await uart.recv_bytes(bootloader.read_response_len(len(words)))
    got = bootloader.parse_words(raw, len(words))
    log.info("uart_tx => %s", raw.hex(" "))
    complaint = bootloader.compare_words(words, got, bootloader.RAM_BASE)
    assert complaint is None, f"RAM readback mismatch (wrote {listed}): {complaint}"


# Bank 0 control, then bank 1 (gen_sram[4..7], ram_addr[10] = haddr[12]) low
# and mid. Clear of the bootloader's stack frame in the top bytes of RAM.
BANK_ADDRS = (0x0000, 0x1000, 0x1800)


@cocotb.test()
async def test_ram_banks(dut):
    """Round-trip words in both SRAM banks, so a broken bank 1 shows up on its own."""
    uart = await bring_up(dut)
    await uart.wait_for(bootloader.GREETING, timeout_ms=GREETING_TIMEOUT_MS)

    bad = []
    for n, offset in enumerate(BANK_ADDRS):
        addr = bootloader.RAM_BASE + offset
        words = [0xA5C3_1E87 ^ ((n * 2 + i + 1) * 0x0101_0101) for i in range(2)]
        await soc.bootloader_write(GlDut(dut), uart, addr, words, verify=False)
        uart.drain_bytes()
        with uart.binary_mode():
            await soc.uart_rx_send_bytes(GlDut(dut), bootloader.frame_read(addr, len(words)))
            raw = await uart.recv_bytes(bootloader.read_response_len(len(words)))
        got = bootloader.parse_words(raw, len(words))
        complaint = bootloader.compare_words(words, got, addr)
        log.info("bank %d @ %#010x: wrote %s, read %s -> %s", offset >> 12 & 1, addr,
                 " ".join(f"{w:08x}" for w in words), raw.hex(" "), complaint or "OK")
        if complaint:
            bad.append(f"{addr:#010x}: {complaint}")
    assert not bad, "RAM readback mismatch: " + "; ".join(bad)
