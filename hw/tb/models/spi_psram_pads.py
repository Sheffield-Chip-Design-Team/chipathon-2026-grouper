"""Attach an APS6404L model to the SoC's GPIO pads.

hw/tb/models/aps6404l.py decodes the protocol; this drives it from the wires.
The SPI master reaches the outside world through the GPIO mux (io_ss) rather
than through dedicated ports, so at the top level the device hangs off pads
4-7 - the alternate-function assignment in hw/rtl/io_ss.sv:

    pad 4  SPI_M_SS    SoC output   CE#
    pad 5  SPI_M_SCK   SoC output   SCLK
    pad 6  SPI_M_MOSI  SoC output   SI
    pad 7  SPI_M_MISO  SoC input    SO

Sampling is driven off the SoC clock rather than off SCK directly, for the
same reason hw/tb/spi_m/spi_m_utils.py does it: SCK, MOSI and CS# all change
on the same clock edge inside the DUT, so triggering on an SCK edge races
them. Reading all three on the clock edge, and detecting the SCK transition
from the previously-sampled values, gives the pre-edge levels a real device
would capture with no delta-cycle guesswork.

MISO goes back through the testbench's PadModel rather than onto gpio_in
directly: PadModel recomputes gpio_in from its own `drive` value every clock
edge, so writing gpio_in here would be overwritten within the cycle.
"""

import logging

import cocotb
from cocotb.triggers import RisingEdge

from hw.tb.models.aps6404l import APS6404L

log = logging.getLogger("cocotb.spi_psram_pads")

# Alternate-function pad assignment, from hw/rtl/io_ss.sv.
PIN_SPI_M_SS = 4
PIN_SPI_M_SCK = 5
PIN_SPI_M_MOSI = 6
PIN_SPI_M_MISO = 7

SPI_M_PADS_MASK = (
    (1 << PIN_SPI_M_SS)
    | (1 << PIN_SPI_M_SCK)
    | (1 << PIN_SPI_M_MOSI)
    | (1 << PIN_SPI_M_MISO)
)

# The QSPI controller's pads (hw/rtl/io_ss.sv). In single-bit SPI mode it
# drives SIO0 and samples SIO1; once the device is in QPI mode all four SIO
# pads carry data. CE#0 selects the PSRAM.
PIN_QSPI_SCK = 8
PIN_QSPI_CE_N0 = 9
PIN_QSPI_SIO0 = 11
PIN_QSPI_SIO1 = 12
PIN_QSPI_SIO2 = 13
PIN_QSPI_SIO3 = 14
QSPI_SPI_PINS = dict(ss=PIN_QSPI_CE_N0, sck=PIN_QSPI_SCK, mosi=PIN_QSPI_SIO0, miso=PIN_QSPI_SIO1,
                     sio=(PIN_QSPI_SIO0, PIN_QSPI_SIO1, PIN_QSPI_SIO2, PIN_QSPI_SIO3))


class PsramPadSlave:
    """Drive an APS6404L from the SoC's GPIO pads.

    `pads` is the test's PadModel; the device's SO bit is published through
    its set_pads() so the pad cell stays the single owner of gpio_in.
    """

    def __init__(self, dut, pads, cpol=0, device=None, ss=PIN_SPI_M_SS, sck=PIN_SPI_M_SCK,
                 mosi=PIN_SPI_M_MOSI, miso=PIN_SPI_M_MISO, sio=None):
        self.dut = dut
        # SIO0..SIO3 pads, for a device that enters QPI mode; None if the
        # bus is single-bit only (the SPI master).
        self.pins_sio = sio
        self.pads = pads
        self.cpol = cpol
        self.pin_ss, self.pin_sck, self.pin_mosi, self.pin_miso = ss, sck, mosi, miso
        self.device = device if device is not None else APS6404L()
        self._task = None

        # Wire-level observability, alongside the model's decoded view.
        self.sck_cycles = 0
        self.cs_windows = 0

    # The decoded view lives on the device; forward it so a test does not
    # have to know which half of the pair holds what.
    @property
    def transactions(self):
        return self.device.transactions

    def check_termination(self):
        self.device.check_termination()

    def last(self, opcode=None):
        return self.device.last(opcode)

    def start(self):
        self._task = cocotb.start_soon(self._run())
        return self

    def stop(self):
        if self._task is not None:
            self._task.cancel()

    def _pad_out(self, pin):
        return (int(self.dut.gpio_out.value) >> pin) & 1

    def _pad_oe(self, pin):
        return (int(self.dut.gpio_oe.value) >> pin) & 1

    def _drive_miso(self, bit):
        self.pads.set_pads(bit << self.pin_miso, 1 << self.pin_miso)

    def _sio_in(self):
        out = int(self.dut.gpio_out.value)
        return sum(((out >> pin) & 1) << i for i, pin in enumerate(self.pins_sio))

    def _drive_sio(self, nibble):
        mask = sum(1 << pin for pin in self.pins_sio)
        value = sum(((nibble >> i) & 1) << pin for i, pin in enumerate(self.pins_sio))
        self.pads.set_pads(value, mask)

    async def _run(self):
        dut = self.dut

        # The device requires CE# high before any operation (datasheet
        # section 8.4). Until io_ss hands the pads over, gpio_oe is low and
        # the model simply sees no edges.
        await RisingEdge(dut.clk)
        prev_sck = self._pad_out(self.pin_sck)
        prev_mosi = self._pad_out(self.pin_mosi)
        prev_csn = self._pad_out(self.pin_ss)
        prev_sio = self._sio_in() if self.pins_sio else 0
        cs_was_high = True

        # The sampling edge takes SCK to its active level: rising for mode 0
        # (CPOL=0), falling for mode 3. In both, the device launches SO on
        # the opposite edge so it is stable across the master's sample.
        active = 0 if self.cpol else 1

        while True:
            await RisingEdge(dut.clk)

            # Read the values the wires held during the cycle just ending,
            # before this edge's non-blocking updates land.
            selected = self._pad_oe(self.pin_ss)
            sck = self._pad_out(self.pin_sck)
            mosi = self._pad_out(self.pin_mosi)
            csn = self._pad_out(self.pin_ss)
            sio = self._sio_in() if self.pins_sio else 0

            if not selected:
                # Pads not yet in alternate-function mode - nothing to do.
                prev_sck, prev_mosi, prev_csn, prev_sio = sck, mosi, csn, sio
                continue

            sampling = (sck == active) and (prev_sck != active)

            if prev_csn == 0 and sampling:
                # Counted on the first sampled bit rather than on CS# going
                # low: io_ss hands the pads over with CS# still reading low
                # for a cycle before the block drives it, and counting that
                # would report a window that never carried any traffic.
                if cs_was_high:
                    cs_was_high = False
                    self.cs_windows += 1

                self.sck_cycles += 1
                if self.pins_sio and self.device.qpi_mode:
                    self.device.feed_nibble(prev_sio)
                    out = 0
                    for bit in self.device._out_bits[:4]:
                        out = (out << 1) | bit
                    out <<= 4 - min(4, len(self.device._out_bits))
                    self._drive_sio(out if self.device._phase == "data_out" else 0)
                    # This loop sees the sampling edge one HCLK late (the
                    # falling edge at CLKDIV 0), and PadModel would add another
                    # HCLK: a whole SCK period that the real device's tCO does
                    # not have. Put the nibble on the pads now, so it is
                    # launched at the falling edge, as the device does.
                    if hasattr(self.pads, "apply_now"):
                        self.pads.apply_now()
                else:
                    self.device.feed_bit(prev_mosi)
                    self._drive_miso(self.device.miso)

            if csn == 1 and not cs_was_high:
                # CS# has gone high: end the transaction and park SO low.
                cs_was_high = True
                self.device.cs_high()
                if self.pins_sio:
                    self._drive_sio(0)
                else:
                    self._drive_miso(0)

            prev_sck, prev_mosi, prev_csn, prev_sio = sck, mosi, csn, sio
