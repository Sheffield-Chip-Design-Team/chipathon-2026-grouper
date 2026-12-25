"""The Tiny Tapeout QSPI PMOD on the SoC's pads: a W25Q128JV flash and two APS6404L PSRAMs on one bus.

Wired as column D of docs/guide/bring-up-plan.md, which is also the Nexys A7
build's header JA:

    pad 8  SCK          pad 9  RAM A select      pad 10  flash select
    pads 11-14  SD0-SD3                          RAM B select: open, pulled high

The chip selects have pull-ups, so a pad that is not driven reads 1. Every
device sees SCK and SD all the time and acts only while selected. Checked on
every clock: at most one device selected, and no line driven from both ends.
In single-bit mode SD2 and SD3 are the flash's WP# and HOLD#, so they have to be
driven high while it is selected.

Like PsramPadSlave, this samples on dut.clk and sees an SCK edge one clock late,
which at CLKDIV 0 is the falling edge: where the devices launch. apply_now()
puts the data on the pads there, without PadModel's extra clock.
"""

import cocotb
from cocotb.triggers import RisingEdge

from hw.tb.models.aps6404l import APS6404L
from hw.tb.models.w25q128jv import W25Q128JV

SCK, CS_RAM_A, CS_FLASH = 8, 9, 10
SIO = (11, 12, 13, 14)
SIO_MASK = sum(1 << p for p in SIO)


class QspiPmod:
    def __init__(self, dut, pads, flash=None):
        self.dut, self.pads = dut, pads
        self.flash = flash or W25Q128JV()
        self.ram_a = APS6404L(name="ram_a")
        self.ram_b = APS6404L(name="ram_b")      # never selected
        self.errors = []
        self._task = None

    def start(self):
        self._task = cocotb.start_soon(self._run())
        return self

    def stop(self):
        self._task.cancel()

    def _wires(self):
        out, oe = int(self.dut.gpio_out.value), int(self.dut.gpio_oe.value)
        level = lambda pin, idle: (out >> pin) & 1 if (oe >> pin) & 1 else idle
        sio = sum(level(p, 1) << i for i, p in enumerate(SIO))
        sio_oe = sum(((oe >> p) & 1) << i for i, p in enumerate(SIO))
        return level(SCK, 0), level(CS_RAM_A, 1), level(CS_FLASH, 1), sio, sio_oe

    def _error(self, text):
        if text not in self.errors:
            self.errors.append(text)

    def _drive(self, value, lines):
        """Drive `lines` (a mask of SD0-3); the rest go back to idle low."""
        self._lines = lines
        self.pads.set_pads(sum(((value >> i) & 1) << p for i, p in enumerate(SIO)), SIO_MASK)
        self.pads.apply_now()

    async def _run(self):
        self._lines = 0
        active = None
        await RisingEdge(self.dut.clk)
        sck0, _, _, sio0, _ = self._wires()
        while True:
            await RisingEdge(self.dut.clk)
            sck, cs_a, cs_f, sio, sio_oe = self._wires()
            if not cs_a and not cs_f:
                self._error("PSRAM and flash selected together")
            now = self.ram_a if not cs_a else self.flash if not cs_f else None
            if active is not None and now is not active:
                active.cs_high()
                self._drive(0, 0)
            active = now
            if active is not None:
                if sio_oe & self._lines:
                    self._error(f"contention: SIO driven 0b{sio_oe:04b} by the SoC, 0b{self._lines:04b} by the PMOD")
                if active is self.flash and sck and not sck0 and (sio0 & 0b1100) != 0b1100:
                    self._error("WP# or HOLD# low during a flash command")
                if sck and not sck0:
                    self._clock(active, sio0)
            sck0, sio0 = sck, sio

    def _clock(self, device, sio):
        if device.qpi_mode:
            device.feed_nibble(sio)
            if device._phase == "data_out":
                bits = (device._out_bits + [0] * 4)[:4]
                self._drive(int("".join(map(str, bits)), 2), 0b1111)
        else:
            device.feed_bit(sio & 1)
            driving = device.driving if device is self.flash else bool(device._out_bits)
            if driving:
                self._drive(device.miso << 1, 0b0010)
