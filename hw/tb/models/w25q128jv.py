"""A behavioural Winbond W25Q128JV (128 Mb serial NOR), the flash on the Tiny Tapeout QSPI PMOD.

Same interface as APS6404L (feed_bit / cs_high / miso), so the pad wiring in
qspi_pmod.py can clock either. Single-bit SPI only: the controller's quad mode
sends the opcode on four lines, which this part does not accept from power-up.

Commands: READ JEDEC ID 0x9F, READ STATUS 1/2 0x05/0x35, READ 0x03, FAST READ
0x0B (8 dummy clocks), WRITE ENABLE/DISABLE 0x06/0x04, PAGE PROGRAM 0x02,
SECTOR ERASE 0x20 (4 KiB), BLOCK ERASE 0xD8 (64 KiB), RESET 0x66 then 0x99.

As on the part: program only clears bits and wraps inside its 256-byte page;
program and erase need WEL, start when CS# rises on a byte boundary, and leave
BUSY set for a while. A command other than a status read during BUSY, or an
unknown opcode, is ignored by the part and recorded in `errors` here.

Not modelled: block protection, quad commands, security registers, and real
times (busy_ns below is short so that a simulation can wait for it; the part
takes milliseconds to program and tens to hundreds of milliseconds to erase).
"""

import logging

from cocotb.utils import get_sim_time

log = logging.getLogger("cocotb.w25q128jv")

SIZE = 16 << 20
PAGE = 256
ID_TYPE_IQ = 0x40        # what the PMOD used on the Nexys returns
ID_TYPE_IM = 0x70


class W25Q128JV:
    qpi_mode = False

    def __init__(self, id_type=ID_TYPE_IQ, busy_ns=20_000, reset_ns=30_000):
        self.id = [0xEF, id_type, 0x18]
        self.memory = {}                 # sparse; an absent byte is `blank`
        self.blank = 0x5A                # not erased, so a skipped erase shows
        self.erased = set()              # 4 KiB sectors erased since the start
        self.busy_ns, self.reset_ns = busy_ns, reset_ns
        self.wel = False
        self.reset_enabled = False
        self.busy_until = 0
        self.commands = []               # (opcode, address or None)
        self.errors = []
        self._clear()

    # -- storage --------------------------------------------------------------
    def read(self, addr):
        addr %= SIZE
        return self.memory.get(addr, 0xFF if addr >> 12 in self.erased else self.blank)

    def word(self, addr):
        return int.from_bytes(bytes(self.read(addr + i) for i in range(4)), "little")

    def _erase(self, addr, size):
        base = addr & ~(size - 1) & (SIZE - 1)
        for a in [a for a in self.memory if base <= a < base + size]:
            del self.memory[a]
        self.erased.update(range(base >> 12, (base + size) >> 12))

    # -- wire -----------------------------------------------------------------
    def _clear(self):
        self._n = 0                      # clocks since CS# fell
        self._shift = 0
        self._op = None
        self._ignore = False
        self._addr = None
        self._data = []
        self._out = []                   # bits queued for DO, MSB first
        self._source = None

    @property
    def driving(self):
        return bool(self._out)

    @property
    def miso(self):
        return self._out[0] if self._out else 0

    def _busy(self):
        return get_sim_time("ns") < self.busy_until

    def _status(self):
        return (self.wel << 1) | self._busy()

    def feed_bit(self, mosi):
        """One rising SCK edge: sample DI, then queue what DO shows next."""
        if self._out:
            self._out.pop(0)
        self._shift = ((self._shift << 1) | mosi) & 0xFF
        self._n += 1
        if self._n % 8 == 0:
            self._byte(self._n // 8, self._shift)
        if self._source and not self._out:
            byte = self._source()
            self._out = [(byte >> s) & 1 for s in range(7, -1, -1)]

    def _byte(self, count, value):
        if count == 1:
            self._begin(value)
        elif self._ignore:
            return
        elif self._op in (0x03, 0x0B, 0x02, 0x20, 0xD8):
            if count <= 4:
                self._addr = ((self._addr or 0) << 8) | value
                if count == 4:
                    self.commands[-1] = (self._op, self._addr)
                    if self._op == 0x03:
                        self._stream()
            elif self._op == 0x0B and count == 5:
                self._stream()
            elif self._op == 0x02:
                self._data.append(value)

    def _begin(self, op):
        self._op = op
        if self._busy() and op not in (0x05, 0x35):
            self.errors.append(f"opcode 0x{op:02x} while busy")
            self._ignore = True
            return
        self.commands.append((op, None))
        if op != 0x99 and op != 0x66:
            self.reset_enabled = False
        if op == 0x9F:
            it = iter(self.id)
            self._source = lambda: next(it, 0)
        elif op == 0x05:
            self._source = self._status
        elif op == 0x35:
            self._source = lambda: 0x02          # QE
        elif op not in (0x03, 0x0B, 0x02, 0x20, 0xD8, 0x04, 0x06, 0x66, 0x99):
            self.errors.append(f"unsupported opcode 0x{op:02x}")
            self._ignore = True

    def _stream(self):
        pos = [self._addr]

        def nxt():
            byte = self.read(pos[0])
            pos[0] += 1
            return byte
        self._source = nxt

    def cs_high(self):
        op, whole, n = self._op, self._n % 8 == 0, self._n // 8
        if op is not None and not self._ignore and whole:
            if n == 1 and op in (0x06, 0x04):
                self.wel = op == 0x06
            elif n == 1 and op == 0x66:
                self.reset_enabled = True
            elif n == 1 and op == 0x99 and self.reset_enabled:
                self.wel = self.reset_enabled = False
                self.busy_until = get_sim_time("ns") + self.reset_ns
            elif op in (0x20, 0xD8) and n == 4 or op == 0x02 and n > 4:
                self._commit(op)
        self._clear()

    def _commit(self, op):
        if not self.wel:
            self.errors.append(f"opcode 0x{op:02x} without write enable")
            return
        if op == 0x02:
            page = self._addr & ~(PAGE - 1)
            for i, byte in enumerate(self._data):
                a = page | ((self._addr + i) % PAGE)
                self.memory[a] = self.read(a) & byte
        else:
            self._erase(self._addr, 4096 if op == 0x20 else 65536)
        self.wel = False
        self.busy_until = get_sim_time("ns") + self.busy_ns
