"""A behavioural Micron N25Q032A (32 Mb serial NOR) for the QSPI block tests.

Wire-level: watches one CE# bit of qspi_ce_n_o, samples qspi_sio_o on rising
SCK, and drives qspi_sio_i after falling SCK, as the part does in SPI modes 0
and 3. It checks that the controller has released every line the flash is
driving (no contention) and records each command.

Protocols (N25Q032A datasheet, "SPI protocols"):
  extended  opcode on DQ0; address and data per command
  quad I/O  everything on DQ[3:0]; entered by WRITE ENHANCED VOLATILE
            CONFIGURATION REGISTER (0x61) with bit 7 = 0, after WRITE ENABLE

Commands: READ ID 0x9E/0x9F (extended only), MULTIPLE I/O READ ID 0xAF,
READ 0x03 (extended only), FAST READ 0x0B, QUAD OUTPUT FAST READ 0x6B, QUAD
I/O FAST READ 0xEB, WRITE ENABLE 0x06, WRITE DISABLE 0x04, READ/WRITE
VOLATILE CONFIG 0x85/0x81, READ/WRITE ENHANCED VOLATILE CONFIG 0x65/0x61.
Dummy clocks default to 8 for FAST READ / QUAD OUTPUT FAST READ in extended
SPI and 10 for QUAD I/O FAST READ and for every fast read in quad I/O; VCR
bits [7:4] = 1..14 override that for all of them.
"""

import logging
import random

import cocotb
from cocotb.triggers import Edge, FallingEdge, First, RisingEdge, Timer

log = logging.getLogger("cocotb.n25q032a")

ID = [0x20, 0xBA, 0x16, 0x10]       # Micron, N25Q, 32 Mb, then the EDID length
SIZE = 4 << 20


class _Deselect(Exception):
    pass


class N25Q032A:
    def __init__(self, dut, ce_bit=1, seed=0x25):
        self.dut = dut
        self.ce_bit = ce_bit
        rng = random.Random(seed)
        self.mem = bytearray(rng.getrandbits(8) for _ in range(SIZE))
        self.quad = False                 # quad I/O protocol
        self.vcr = 0xFB                   # dummy bits [7:4] = 0xF: per-command default
        self.evcr = 0xDF                  # bit 7 = 1: quad I/O protocol off
        self.wel = False
        self.commands = []                # (opcode, address or None, protocol)
        self.errors = []
        self._driving = 0                 # SIO lines the flash drives

    def start(self):
        cocotb.start_soon(self._run())
        return self

    # -- pins -----------------------------------------------------------------
    def _cs(self):
        return (int(self.dut.qspi_ce_n_o.value) >> self.ce_bit) & 1

    def _release(self):
        self._driving = 0
        self.dut.qspi_sio_i.value = 0

    async def _sck(self, edge):
        """Wait for an SCK edge; raise _Deselect if CE# rises first (SCK stops
        when the controller deselects, so a bare edge wait would hang)."""
        sck = edge(self.dut.qspi_sck_o)
        ce = Edge(self.dut.qspi_ce_n_o)
        while True:
            fired = await First(sck, ce)
            if self._cs():
                raise _Deselect()
            if fired is sck:
                return

    async def _rise(self):
        await self._sck(RisingEdge)
        await Timer(1, unit="ps")
        if self._cs():
            raise _Deselect()
        if self._driving:
            oe = int(self.dut.qspi_sio_oe.value)
            if oe & self._driving:
                self.errors.append(f"contention: controller drives SIO 0b{oe:04b} while the "
                                   f"flash drives 0b{self._driving:04b}")

    async def _rx(self, groups, width):
        v = 0
        for _ in range(groups):
            await self._rise()
            v = (v << width) | (int(self.dut.qspi_sio_o.value) & ((1 << width) - 1))
        return v

    async def _rx_bytes(self, n, width):
        return [await self._rx(8 // width, width) for _ in range(n)]

    async def _dummy(self, n):
        for _ in range(n):
            await self._rise()

    async def _tx_stream(self, next_byte, width):
        """Drive bytes until deselected: DQ1 alone in x1, DQ[3:0] in x4."""
        self._driving = 0b0010 if width == 1 else 0b1111
        while True:
            byte = next_byte()
            for shift in range(8 - width, -1, -width):
                await self._sck(FallingEdge)
                g = (byte >> shift) & ((1 << width) - 1)
                self.dut.qspi_sio_i.value = (g << 1) if width == 1 else g
                await self._rise()

    def _dummies(self, op):
        d = self.vcr >> 4
        if 1 <= d <= 14:
            return d
        return 10 if (self.quad or op == 0xEB) else 8

    # -- protocol --------------------------------------------------------------
    async def _run(self):
        while True:
            while not (self._cs() == 0):
                await Edge(self.dut.qspi_ce_n_o)
            try:
                await self._command()
            except _Deselect:
                pass
            self._release()
            while self._cs() == 0:
                await Edge(self.dut.qspi_ce_n_o)

    async def _command(self):
        w = 4 if self.quad else 1
        op = await self._rx(8 // w, w)
        proto = "quad" if self.quad else "extended"
        addr = None
        if op in (0x9E, 0x9F, 0xAF):
            if op != 0xAF and self.quad:
                return self._unsupported(op)
            self.commands.append((op, None, proto))
            it = iter(ID * 64)
            await self._tx_stream(lambda: next(it), w)
        elif op in (0x03, 0x0B, 0x6B, 0xEB):
            if op == 0x03 and self.quad:
                return self._unsupported(op)
            aw = 4 if (self.quad or op == 0xEB) else 1
            a = await self._rx_bytes(3, aw)
            addr = (a[0] << 16) | (a[1] << 8) | a[2]
            self.commands.append((op, addr, proto))
            if op != 0x03:
                await self._dummy(self._dummies(op))
            dw = 4 if (self.quad or op in (0x6B, 0xEB)) else 1
            pos = [addr]

            def nxt():
                b = self.mem[pos[0]]
                pos[0] = (pos[0] + 1) % SIZE
                return b
            await self._tx_stream(nxt, dw)
        elif op == 0x06:
            self.commands.append((op, None, proto))
            self.wel = True
        elif op == 0x04:
            self.commands.append((op, None, proto))
            self.wel = False
        elif op in (0x85, 0x65):
            self.commands.append((op, None, proto))
            reg = self.vcr if op == 0x85 else self.evcr
            await self._tx_stream(lambda: reg, w)
        elif op in (0x81, 0x61):
            self.commands.append((op, None, proto))
            (v,) = await self._rx_bytes(1, w)
            if not self.wel:
                log.info("write config 0x%02x ignored: WEL clear", op)
                return
            # The register takes the value when CE# rises.
            while self._cs() == 0:
                await Edge(self.dut.qspi_ce_n_o)
            if op == 0x81:
                self.vcr = v
            else:
                self.evcr = v
                self.quad = not (v >> 7) & 1
                log.info("quad I/O protocol %s", "on" if self.quad else "off")
            self.wel = False
            raise _Deselect()
        else:
            self._unsupported(op)

    def _unsupported(self, op):
        self.errors.append(f"opcode 0x{op:02x} not supported in {'quad I/O' if self.quad else 'extended'} protocol")
