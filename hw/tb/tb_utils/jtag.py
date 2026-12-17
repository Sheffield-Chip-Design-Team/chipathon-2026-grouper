"""JTAG driver for Hazard3's debug transport module (DTM) and debug module.

Bit-banged on the SoC's jtag_tck/tms/tdi/tdo ports at TCK = 1 MHz. Used by
hw/tb/top/test_hazard3.py and by the debugger tests in hw/tb/top/test_soc.py.
"""
from cocotb.triggers import Timer

# Debug module registers (DMI addresses) and fields.
DATA0, DMCONTROL, DMSTATUS, ABSTRACTCS, COMMAND, PROGBUF0 = 0x04, 0x10, 0x11, 0x16, 0x17, 0x20
DPC = 0x7B1
SBCS, SBADDRESS0, SBDATA0 = 0x38, 0x39, 0x3C
DMACTIVE = 1 << 0
NDMRESET = 1 << 1
CLRRESETHALTREQ = 1 << 2
SETRESETHALTREQ = 1 << 3
ACKHAVERESET = 1 << 28
HARTRESET = 1 << 29
RESUMEREQ = 1 << 30
ALLHALTED, ALLRUNNING, ALLRESUMEACK, ALLHAVERESET = 9, 11, 17, 19
IR_DTMCS, IR_DMI = 0x10, 0x11


SBBUSYERROR = 1 << 22
SBBUSY = 1 << 21
SBERROR_SHIFT = 12
SBERROR_MASK = 0x7 << SBERROR_SHIFT


class Jtag:
    def __init__(self, dut):
        self.dut = dut
        self.half_ns = 500           # TCK = 1 MHz
        self.idle = 20               # Run-Test/Idle TCKs between a DMI update and its capture

    async def clock(self, tms, tdi=0):
        self.dut.jtag_tms.value = tms
        self.dut.jtag_tdi.value = tdi
        await Timer(self.half_ns, unit="ns")
        tdo = int(self.dut.jtag_tdo.value)
        self.dut.jtag_tck.value = 1
        await Timer(self.half_ns, unit="ns")
        self.dut.jtag_tck.value = 0
        return tdo

    async def reset(self):
        for _ in range(6):
            await self.clock(1)
        await self.clock(0)

    async def scan(self, bits, value, ir=False):
        """From Run-Test/Idle, shift IR or DR and return to idle."""
        for tms in ([1, 1, 0, 0] if ir else [1, 0, 0]):
            await self.clock(tms)
        out = 0
        for i in range(bits):
            out |= await self.clock(1 if i == bits - 1 else 0, (value >> i) & 1) << i
        await self.clock(1)
        await self.clock(0)
        return out

    async def dmi(self, addr, data=0, write=False, idle=None):
        """One DMI access. W_PADDR = 9, so 7 address bits. idle is the number of
        TCK cycles spent in Run-Test/Idle before the result is shifted out."""
        await self.scan(41, (addr << 34) | (data << 2) | (2 if write else 1))
        for _ in range(self.idle if idle is None else idle):
            await self.clock(0)
        out = await self.scan(41, 0)
        assert out & 3 == 0, f"DMI error {out & 3} at {addr:#x}"
        return (out >> 2) & 0xFFFF_FFFF

    async def wait_status(self, bit):
        for _ in range(20):
            if (await self.dmi(DMSTATUS) >> bit) & 1:
                return
        raise AssertionError(f"dmstatus bit {bit} never set")

    async def abstract(self, command):
        """Run an abstract command; fail on cmderr (and clear it)."""
        await self.dmi(COMMAND, command, write=True)
        for _ in range(20):
            cs = await self.dmi(ABSTRACTCS)
            if not (cs >> 12) & 1:                     # busy
                break
        else:
            raise AssertionError(f"abstract command {command:#x} still busy")
        err = (cs >> 8) & 7
        if err:
            await self.dmi(ABSTRACTCS, 7 << 8, write=True)
        assert err == 0, f"abstract command {command:#x}: cmderr {err}"

    async def read_gpr(self, n):
        await self.abstract(0x0022_1000 | n)           # 32-bit read of xn into data0
        return await self.dmi(DATA0)

    async def read_csr(self, csr):
        """Hazard3's abstract commands reach GPRs only: read a CSR through the
        program buffer (csrr s0, csr; ebreak), then s0. s0 is restored."""
        s0 = await self.read_gpr(8)
        await self.dmi(PROGBUF0, 0x0000_2473 | (csr << 20), write=True)   # csrr s0, csr
        await self.dmi(PROGBUF0 + 1, 0x0010_0073, write=True)             # ebreak
        await self.abstract(0x0004_0000)                                  # postexec
        value = await self.read_gpr(8)
        await self.dmi(DATA0, s0, write=True)
        await self.abstract(0x0023_1008)                                  # write s0 back
        return value

    async def status(self, bit):
        return (await self.dmi(DMSTATUS) >> bit) & 1

    async def sba_read(self, addr):
        await self.dmi(SBCS, 0x0014_0000, write=True)   # 32-bit, read on address
        await self.dmi(SBADDRESS0, addr, write=True)
        return await self.dmi(SBDATA0)

    async def sba_write(self, addr, data):
        await self.dmi(SBCS, 0x0004_0000, write=True)   # 32-bit
        await self.dmi(SBADDRESS0, addr, write=True)
        await self.dmi(SBDATA0, data, write=True)

    async def sba_check(self):
        """Return sbcs.sberror (0 = no error) after an SBA access, and fail on
        sbbusyerror or an access still in flight."""
        sbcs = await self.dmi(SBCS)
        assert not sbcs & SBBUSY, f"system bus still busy: sbcs={sbcs:#x}"
        assert not sbcs & SBBUSYERROR, f"sbbusyerror: sbcs={sbcs:#x}"
        return (sbcs & SBERROR_MASK) >> SBERROR_SHIFT

    async def sba_clear_error(self):
        """sberror and sbbusyerror are write-1-to-clear."""
        await self.dmi(SBCS, SBERROR_MASK | SBBUSYERROR, write=True)

    async def halt(self):
        await self.dmi(DMCONTROL, DMACTIVE | (1 << 31), write=True)    # haltreq
        await self.wait_status(ALLHALTED)
        await self.dmi(DMCONTROL, DMACTIVE, write=True)

    async def resume(self):
        await self.dmi(DMCONTROL, DMACTIVE | RESUMEREQ, write=True)
        await self.wait_status(ALLRESUMEACK)
        await self.dmi(DMCONTROL, DMACTIVE, write=True)

    async def open_dm(self):
        """Reset the TAP, select the DMI and activate the debug module."""
        await self.reset()
        await self.scan(5, IR_DMI, ir=True)
        await self.dmi(DMCONTROL, DMACTIVE, write=True)
