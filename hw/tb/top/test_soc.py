"""Top-level SoC testbench (cocotb).

Replicates hw/tb/top/grouper_soc_hello_tb.sv - clock, reset, firmware-id
report, a UART transmit monitor and a UART receive driver - and adds a pad
model plus GPIO pattern generators the firmware can be scored against.

    CORE=sharc:soc_ip:grouper_soc_directed

    FW_TEST=gpio_echo fusesoc run --no-export $CORE                  # plain
    FW_TEST=gpio_echo fusesoc run --no-export --target=debug $CORE   # + ahb_debug
    FW_TEST=gpio_echo fusesoc run --no-export --target=trace $CORE   # + instruction trace

    COCOTB_LOG_LEVEL=DEBUG FW_TEST=gpio_echo fusesoc run --no-export $CORE

FW_TEST picks the firmware top level from sw/tests. The `trace` target writes
cpu.trace, which hw/tb/top/trace_decode.py turns into cpu_trace.dis in the
work root - and whose tail is dumped to the log automatically when a test
fails. See the soc_test decorator below.

The DUT is grouper_soc_top, so the top-level input synchronisers are in the
path.
"""

import contextlib
import functools
import logging
import os

import cocotb
import cocotb.simulator
import cocotb.utils
from cocotb.clock import Clock
from cocotb.queue import Queue, QueueEmpty

from cocotb.triggers import (
    ClockCycles,
    FallingEdge,
    RisingEdge,
    SimTimeoutError,
    Timer,
    with_timeout,
)

from hw.tb.models.aps6404l import (
    FAST_READ_WAIT as APS_FAST_READ_WAIT,
    OP_FAST_READ as APS_OP_FAST_READ,
    OP_READ as APS_OP_READ,
    OP_RESET as APS_OP_RESET,
    OP_RESET_EN as APS_OP_RESET_EN,
    OP_WRITE as APS_OP_WRITE,
)
from hw.tb.models.qspi_pmod import QspiPmod
from hw.tb.models.spi_psram_pads import QSPI_SPI_PINS, PsramPadSlave
from hw.tb.tb_utils import bootloader
from hw.tb.tb_utils.jtag import ALLRUNNING, Jtag
from hw.tb.top import trace_decode

log = logging.getLogger("cocotb.soc_tb")

# How many decoded instructions to dump when a test fails.
TRACE_TAIL = 64

CLK_FREQ = 10_000_000                 # must match SYS_CLK_HZ in sw/src/config.h
CLK_PERIOD_NS = 1e9 / CLK_FREQ

DEFAULT_BAUD = 19200                  # the default of UART_BAUD_RATE in sw/src/drivers/uart/uart.h

def firmware_baud():
    """The baud the firmware in the ROM was built for.

    UART_BAUD_RATE is a compile-time constant, and the build scripts can
    override it (--baud/FW_BAUD) so a simulated load does not cost a second of
    simulated time. They publish what they used as uart_baud.txt next to the
    code.hex they publish, both resolved against the simulator's working
    directory - so this is read at time zero rather than baked in at
    elaboration, for the same reason report_firmware() reads fw_id.txt.
    """
    try:
        with open("uart_baud.txt") as handle:
            return int(handle.readline().strip())
    except (FileNotFoundError, ValueError):
        return DEFAULT_BAUD

TX_BAUD = firmware_baud()
RX_BAUD = TX_BAUD

# 1/19200 s is 52083.333... ns, which cocotb refuses to round onto the
# simulator's 1 ps grid. Work in whole picoseconds instead - the 0.33 ps
# per bit that rounding loses is nine orders of magnitude below a bit time.

TX_BIT_PS = round(1e12 / TX_BAUD)
RX_BIT_PS = round(1e12 / RX_BAUD)


def rom_baud():
    """The baud the ROM bootloader talks at, if it differs from the image's.

    publish_layout_rom.sh publishes the layout's ROM image, built for 19200,
    and says so in rom_baud.txt; the image after the bank switch runs at
    uart_baud.txt's rate. Without the file the two are the same.
    """
    try:
        with open("rom_baud.txt") as handle:
            return int(handle.readline().strip())
    except (FileNotFoundError, ValueError):
        return TX_BAUD


ROM_BAUD = rom_baud()


def set_uart_baud(baud, tx=True, rx=True):
    """Retime the TB's UART (tx: the monitor on uart_tx, rx: the driver on
    uart_rx). The bit period is a whole, even number of simulator steps, so
    the monitor's half-bit wait is whole too."""
    global TX_BIT_PS, RX_BIT_PS
    step_ps = round(10 ** (cocotb.simulator.get_precision() + 12)) * 2
    period = max(1, round(1e12 / baud / step_ps)) * step_ps
    if tx:
        TX_BIT_PS = period
    if rx:
        RX_BIT_PS = period
    log.info("TB baud%s -> %d (bit period %d ps)",
             "" if tx and rx else " (tx)" if tx else " (rx)", baud, period)

NUM_GPIO = 20
PAD_MASK = (1 << NUM_GPIO) - 1

# Pad split agreed with sw/tests/test_gpio_regs.c and test_gpio_echo.c.
IN_PADS = 0x00FF                      # testbench drives these
OUT_PADS = 0xFF00                     # firmware drives these

# QSPI alternate-function pad assignment.
QSPI_SCK   = 8
QSPI_CE_N0 = 9
QSPI_CE_N1 = 10
QSPI_SIO0  = 11
QSPI_SIO1  = 12
QSPI_SIO2  = 13
QSPI_SIO3  = 14

# Must match GPIO_ECHO_COUNT in sw/tests/test_gpio_echo.c.
GPIO_ECHO_COUNT = 64

# A whole test's worth of simulated time. The firmware prints at 19200 baud,
# so a chatty test is dominated by UART time, not by the CPU.
SIM_TIMEOUT_MS = 200

# GRPR-SPIS-114: clocks from SS rising at the pad to MISO released: the 2-flop
# synchroniser, plus the edge a change may just miss. In simulation it is 2.
MISO_RELEASE_CLKS = 3

# How long to wait for a freshly bank-switched image to report itself. Much
# shorter than SIM_TIMEOUT_MS: by this point the UART is running at the fast
# simulation baud and the image only has to reach its first print, so anything
# beyond a few ms means it is not running at all - and every idle millisecond
# here is ~10k clocks of wall time spent proving nothing.
BOOT_TIMEOUT_MS = 20

# --------------------------------------------------------------------------
# Pad model
# --------------------------------------------------------------------------

class PadModel:
    """A minimal GPIO pad cell, enough to make the firmware self-checking.

    - A pad the SoC drives (`gpio_oe`) loops back to its own input, so
      firmware can verify what it drove by reading GPIO_IN.
    - A pad whose input buffer is off (`gpio_ie` low) reads 0. ahb_gpio_ctrl
      relies on exactly this when it declines to mask GPIO_IN with GPIO_IE.
    - Anything else follows whatever the testbench is driving.

    Pull-ups and pull-downs are not modelled; `gpio_pu`/`gpio_pd` are only
    observed, not acted on.
    """

    def __init__(self, dut):
        self.dut = dut
        self.drive = 0                # what the testbench puts on the pads

    def start(self):
        cocotb.start_soon(self._run())

    async def _run(self):
        while True:
            await RisingEdge(self.dut.clk)
            self.apply_now()

    def apply_now(self):
        """Update gpio_in now rather than at the next clock edge."""
        oe = int(self.dut.gpio_oe.value)
        ie = int(self.dut.gpio_ie.value)
        out = int(self.dut.gpio_out.value)
        self.dut.gpio_in.value = ie & ((out & oe) | (self.drive & ~oe)) & PAD_MASK

    def set_pads(self, value, mask=PAD_MASK):
        """Drive `value` onto the pads selected by `mask`."""
        self.drive = (self.drive & ~mask) | (value & mask)
        # log.debug("pads <= 0x%04x (mask 0x%04x)", value & mask, mask)

    def driven_out(self):
        """What the SoC is currently driving, on the pads it has enabled."""
        return int(self.dut.gpio_out.value) & int(self.dut.gpio_oe.value) & PAD_MASK

# Check Pad Configuration
def check_pad_config(dut):
    """The pad-electrical registers reach the pad interface.

    These only leave the SoC, so firmware cannot check them - it writes a
    distinct nibble pattern to each and this confirms it arrives. The
    GROUPER_LITE chip_core ties all four to 0 whatever the registers hold; its
    gate-level run sets PAD_CTRLS_TIED so that is what gets checked.
    """
    tied = os.environ.get("PAD_CTRLS_TIED") == "1"
    for name, expected in (
        ("gpio_pu", 0x000F),
        ("gpio_pd", 0x00F0),
        ("gpio_cs", 0x0F00),
        ("gpio_sl", 0xF000),
    ):
        expected = 0 if tied else expected
        actual = int(getattr(dut, name).value) & PAD_MASK
        log.info("CHECK %-10s got 0x%04x  expected 0x%04x", name, actual, expected)
        assert actual == expected, f"{name}: got {actual:#06x}, expected {expected:#06x}"

# --------------------------------------------------------------------------
# GPIO pattern generators
# --------------------------------------------------------------------------
#
# Each yields 8-bit values for the low byte. Consecutive values must differ:
# the firmware detects a new pattern by watching GPIO_IN change rather than by
# a separate strobe, which keeps a pad free and the handshake simple.

def walking_ones(width=8, laps=1):
    """0x01, 0x02, 0x04 ... one hot, rotating left."""
    for _ in range(laps):
        for i in range(width):
            yield 1 << i


def walking_zeros(width=8, laps=1):
    """The inverse: a single low bit sweeping through a field of ones."""
    mask = (1 << width) - 1
    for _ in range(laps):
        for i in range(width):
            yield mask ^ (1 << i)


def knight_rider(width=8, sweeps=2):
    """A single bit bouncing off both ends, without repeating at the turn."""
    for _ in range(sweeps):
        for i in range(width):
            yield 1 << i
        for i in range(width - 2, 0, -1):
            yield 1 << i


def counter(count, start=0, step=1, width=8):
    """A plain ramp - catches bit-ordering and lane mistakes."""
    mask = (1 << width) - 1
    for i in range(count):
        yield (start + i * step) & mask


def gray_code(count, width=8):
    """Exactly one bit changes per step, so a glitchy input path shows up."""
    mask = (1 << width) - 1
    for i in range(count):
        yield (i ^ (i >> 1)) & mask


def lfsr8(count, seed=0xACE1 & 0xFF):
    """Maximal-length 8-bit LFSR (taps x^8+x^6+x^5+x^4+1, 0xB8).

    Pseudo-random but fully deterministic, so a failure is reproducible.
    Cycles through all 255 non-zero states before repeating.
    """
    state = seed or 1
    for _ in range(count):
        yield state
        lsb = state & 1
        state >>= 1
        if lsb:
            state ^= 0xB8


def checkerboard(count):
    """0xAA / 0x55 - every pad toggles on every step, worst case for coupling."""
    for i in range(count):
        yield 0xAA if i % 2 == 0 else 0x55


def dedupe(values):
    """Drop consecutive duplicates, which the change-detect handshake cannot see."""
    last = None
    for v in values:
        if v != last:
            yield v
            last = v


def pattern_stream(count=GPIO_ECHO_COUNT):
    """The stimulus the firmware is scored against, in order."""
    def gen():
        yield from walking_ones()
        yield from walking_zeros()
        yield from knight_rider(sweeps=1)
        yield from gray_code(12)
        yield from checkerboard(6)
        yield from counter(12, start=0x31, step=7)
        yield from lfsr8(24)

    out = []
    for value in dedupe(gen()):
        out.append(value)
        if len(out) == count:
            return out

    raise AssertionError(
        f"pattern_stream only produced {len(out)} distinct values, need {count}"
    )



# --------------------------------------------------------------------------
# UART
# --------------------------------------------------------------------------

class UartMonitor:
    """Decodes the DUT's uart_tx and republishes it as lines.

    The equivalent of the `uart_tx_recv` task and its mailbox in
    grouper_soc_hello_tb.sv. Bytes are echoed to the log as they arrive so a
    hung run still shows how far the firmware got.
    """

    def __init__(self, dut):
        self.dut = dut
        self.lines = []
        self.text = ""
        self._partial = ""
        self.framing_errors = 0
        # Every received byte, for callers that need the raw stream rather than
        # lines of text - the bootloader's 'R' response is binary and contains
        # newlines like any other value. Line assembly still happens below, so
        # a test can use either view.
        self.bytes = Queue()
        # While set, bytes go to the queue only. A read response is machine
        # code: decoding it as text logs line noise, and its 0x0a bytes would
        # split it into "lines" at arbitrary points and leave a half-formed one
        # to corrupt the next real message. See binary_mode().
        self.binary = False
        # While set, every decoded byte is logged with its start-edge time, the
        # bit period each sample waited and the stop bit. For diagnosing a
        # baud mismatch, e.g. around the bank switch in test_chip_core_gl_fw.
        self.trace = False

    def start(self):
        cocotb.start_soon(self._run())

    async def _run(self):
        while True:
            value, ok = await self._recv_byte()
            if not ok:
                self.framing_errors += 1
                if self.framing_errors == 1:
                    log.error(
                        "uart_tx framing error - DUT baud rate does not match "
                        "TX_BAUD (%d). Check CLK_FREQ here against SYS_CLK_HZ "
                        "in sw/src/soc.h",
                        TX_BAUD,
                    )
                continue

            self.bytes.put_nowait(value)

            if self.binary:
                continue

            char = chr(value)
            self.text += char
            if char == "\n":
                log.info("Grouper [UART] : %s", self._partial)
                self.lines.append(self._partial)
                self._partial = ""
            elif char != "\r":
                self._partial += char

    async def _recv_byte(self):
        """One byte, LSB first, sampled in the middle of each bit period.

        Mirrors the SystemVerilog task exactly, including its quirk: a bad
        start bit is reported but does not by itself reject the byte - only
        the stop bit gates acceptance.
        """
        await FallingEdge(self.dut.uart_tx)
        start_ns = cocotb.utils.get_sim_time("ns")
        # TX_BIT_PS is read afresh for every wait, so a byte that straddles a
        # baud change is sampled with a mix of periods: record which ones.
        periods = [TX_BIT_PS // 2]
        await Timer(periods[-1], unit="ps")

        start_ok = int(self.dut.uart_tx.value) == 0
        if not start_ok:
            log.debug("uart_tx: bad start bit")

        value = 0
        for i in range(8):
            periods.append(TX_BIT_PS)
            await Timer(periods[-1], unit="ps")
            value |= int(self.dut.uart_tx.value) << i

        periods.append(TX_BIT_PS)
        await Timer(periods[-1], unit="ps")
        ok = int(self.dut.uart_tx.value) == 1
        if self.trace:
            distinct = sorted(set(periods[1:]))
            log.info(
                "uart_tx byte: edge @%.1f ns, value 0x%02x %r, start %s, stop %s, "
                "half-bit %d ps, bit periods %s ps",
                start_ns, value, chr(value), "ok" if start_ok else "BAD",
                "ok" if ok else "BAD", periods[0], distinct,
            )
        return value, ok

    @contextlib.contextmanager
    def binary_mode(self):
        """Treat everything received inside the block as data, not text."""
        self.binary = True
        try:
            yield self
        finally:
            self.binary = False

    def drain_bytes(self):
        """Discard anything queued on the raw byte stream. Returns the count.

        The byte queue and the line view are fed from the same decoder, so
        text the test consumed as lines - the bootloader's greeting, most
        obviously - is still sitting in the queue afterwards. A binary
        response read on top of that comes out shifted by however many bytes
        were left over. Drain immediately before asking for one.
        """
        dropped = 0
        while True:
            try:
                self.bytes.get_nowait()
            except QueueEmpty:
                if dropped:
                    log.debug("discarded %d stale byte(s) before a binary read", dropped)
                return dropped
            dropped += 1

    async def recv_bytes(self, count, timeout_ms=SIM_TIMEOUT_MS):
        """Exactly `count` raw bytes off the DUT's uart_tx.

        For binary responses. Anything already queued is consumed first, so a
        caller that sends a request and then calls this cannot lose a response
        that arrived while it was still sending.
        """
        async def collect():
            out = bytearray()
            while len(out) < count:
                out.append(await self.bytes.get())
            return bytes(out)

        try:
            return await with_timeout(collect(), timeout_ms, "ms")
        except SimTimeoutError:
            raise AssertionError(
                f"timed out after {timeout_ms} ms waiting for {count} bytes on "
                f"the UART. The bootloader sends nothing until a command is "
                f"complete, so a short response usually means it is still "
                f"waiting for the rest of one"
            ) from None

    async def wait_for(self, needle, timeout_ms=SIM_TIMEOUT_MS):
        """Block until a complete line containing `needle` has been received.

        Waiting for a whole line rather than for the text to appear matters:
        the last character of a match arrives one bit time before the newline
        that publishes the line, so polling `self.text` and then looking the
        line up would lose that race.
        """
        log.debug("waiting for UART line containing %r", needle)

        async def poll():
            seen = 0
            while True:
                for line in self.lines[seen:]:
                    if needle in line:
                        return line
                seen = len(self.lines)
                await Timer(TX_BIT_PS, unit="ps")

        try:
            return await with_timeout(poll(), timeout_ms, "ms")
        except SimTimeoutError:
            last = repr(self.lines[-1]) if self.lines else "(nothing)"
            raise AssertionError(
                f"timed out after {timeout_ms} ms waiting for {needle!r} on the "
                f"UART. Last line seen: {last}"
            ) from None

async def uart_rx_send(dut, char):
    """Send one byte into the DUT's uart_rx, LSB first."""
    value = ord(char) if isinstance(char, str) else char
    log.debug("uart_rx <= %r", chr(value))

    dut.uart_rx.value = 0
    await Timer(RX_BIT_PS, unit="ps")
    for i in range(8):
        dut.uart_rx.value = (value >> i) & 1
        await Timer(RX_BIT_PS, unit="ps")
    dut.uart_rx.value = 1
    await Timer(RX_BIT_PS, unit="ps")

async def uart_rx_send_str(dut, text):
    for char in text:
        await uart_rx_send(dut, char)

async def uart_rx_send_bytes(dut, data):
    """Send a raw byte string into the DUT's uart_rx, back to back.

    No flow control, which is safe here: at CLK_FREQ the CPU has thousands of
    cycles per bit time, so the bootloader always drains its RX FIFO long
    before the next byte lands.
    """
    for value in data:
        await uart_rx_send(dut, value)

# --------------------------------------------------------------------------
# QSPI
# --------------------------------------------------------------------------

def pad_out(dut, pin):
    return (int(dut.gpio_out.value) >> pin) & 1


def pad_oe(dut, pin):
    return (int(dut.gpio_oe.value) >> pin) & 1


async def wait_qspi_select(dut):
    """Wait until PSRAM CE# is asserted and QSPI owns the pads."""

    while True:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

        if (
            pad_oe(dut, QSPI_SCK)
            and pad_oe(dut, QSPI_CE_N0)
            and pad_out(dut, QSPI_CE_N0) == 0
        ):
            return


async def wait_qspi_deselect(dut):
    """Wait until PSRAM CE# returns high."""

    while True:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

        if pad_out(dut, QSPI_CE_N0) == 1:
            return


async def wait_qspi_rising_edge(dut):
    """Detect one rising QSPI SCK edge using the SoC clock."""

    previous = pad_out(dut, QSPI_SCK)

    while True:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

        current = pad_out(dut, QSPI_SCK)

        if previous == 0 and current == 1:
            return

        previous = current


async def capture_single_spi_byte(dut):
    """Capture one MSB-first byte transmitted on SIO0 in SPI mode 0."""

    await wait_qspi_select(dut)

    value = 0

    for _ in range(8):
        await wait_qspi_rising_edge(dut)

        assert pad_oe(dut, QSPI_SIO0) == 1

        value = (
            (value << 1)
            | pad_out(dut, QSPI_SIO0)
        )

    await wait_qspi_deselect(dut)

    return value


async def capture_quad_transaction(dut, groups=10):
    """Capture MSB-first 4-bit groups from SIO[3:0]."""

    await wait_qspi_select(dut)

    values = []

    for _ in range(groups):
        await wait_qspi_rising_edge(dut)

        sio_oe = (
            int(dut.gpio_oe.value)
            >> QSPI_SIO0
        ) & 0xF

        assert sio_oe == 0xF

        nibble = (
            int(dut.gpio_out.value)
            >> QSPI_SIO0
        ) & 0xF

        values.append(nibble)

    await wait_qspi_deselect(dut)

    return values

# --------------------------------------------------------------------------
# Bootloader
# --------------------------------------------------------------------------
#
# The ROM bootloader's half of this lives in sw/boot/bootloader.c and the wire
# format in hw/tb/tb_utils/bootloader.py, which sw/scripts/load_fw.py uses to
# do the same job against real silicon over a serial port.

# Words per 'W'/'R' command. The protocol has no per-word acknowledgement, so
# chunking is what turns "the image is wrong somewhere" into "the image is
# wrong in this 64-word block", and gives progress on a long load.
LOAD_CHUNK_WORDS = 64

async def bootloader_write(dut, uart, addr, words, verify=True):
    """Write `words` to `addr` through the bootloader, optionally reading back."""
    await uart_rx_send_bytes(dut, bootloader.frame_write(addr, words))

    if not verify:
        return

    # A 'W' is not acknowledged, so nothing should have arrived since the last
    # readback - but the greeting the test synchronised on did, and anything
    # the bootloader prints in future would too. Drop it before the response
    # starts, or the words come back rotated by the leftovers.
    uart.drain_bytes()

    # binary_mode keeps the response out of the line logger: it is machine
    # code, and the 0x0a bytes in it would otherwise be logged as "lines".
    with uart.binary_mode():
        await uart_rx_send_bytes(dut, bootloader.frame_read(addr, len(words)))
        raw = await uart.recv_bytes(bootloader.read_response_len(len(words)))

    got = bootloader.parse_words(raw, len(words))
    log.debug("readback %#010x:\n%s", addr, bootloader.format_words(got, addr))

    complaint = bootloader.compare_words(words, got, addr)
    if complaint is not None:
        log.error(
            "readback failed at %#010x: %s\n%s",
            addr, complaint, bootloader.format_diff(words, got, addr),
        )
        raise AssertionError(f"readback failed: {complaint}")


async def load_firmware(dut, uart, image="firmware.bin", addr=bootloader.RAM_BASE,
                        verify=True):
    
    """Load a RAM-linked firmware image into RAM over the UART.

    `image` defaults to the firmware.bin that build_fw.sh publishes into the
    work root, which is also the simulator's working directory.

    Returns the number of words written. Does not boot it - call
    bootloader_boot() for that, once anything else the test wants to set up is
    in place.
    """
    words = bootloader.image_words(image)
    bootloader.check_image(words, addr)

    log.info(
        "loading %s: %d bytes to %#010x at %d baud",
        image, len(words) * bootloader.WORD_BYTES, addr, RX_BAUD,
    )

    for start, chunk in bootloader.chunks(words, LOAD_CHUNK_WORDS):
        await bootloader_write(
            dut, uart, addr + start * bootloader.WORD_BYTES, chunk, verify=verify
        )
        log.debug("loaded %d/%d words", start + len(chunk), len(words))

    log.info("loaded %d words%s", len(words), " (verified)" if verify else "")
    return len(words)


# --------------------------------------------------------------------------
# Backdoor RAM preload
# --------------------------------------------------------------------------
#
# Sending the image over the UART costs ~280 ms of simulated time and ~18 minutes of wall
# clock. So the `default` target writes it straight into the SRAM macros and
# then still sends 'B' - the bank switch, the CPU reset and the refetch from
# RAM all stay under test, and only the bulk transfer is skipped. `boot` is the
# target that still does it the honest way.

RAM_LANES = 4
RAM_BANK_WORDS = 1024   # two banks of four macros: gen_sram[4*bank + lane]

def ram_lane_arrays(dut):
    """Handles to the eight SRAM macro arrays, indexed 4*bank + lane.

    Needs the signals to be public, which the `default` target arranges with
    verilator's --public-flat-rw. Without it the traversal fails, so say so
    rather than letting an AttributeError surface with no explanation.
    """
    try:
        ram = dut.u_grouper_soc_dig_ss.u_ram_ss
        return [
            ram.gen_macro_ram.gen_sram[j].u_wrapper.u_sram_macro.mem
            for j in range(2 * RAM_LANES)
        ]
    except AttributeError as exc:
        raise AssertionError(
            f"cannot reach the SRAM macro arrays for a backdoor preload ({exc}). "
            f"This needs verilator's --public-flat-rw, which the `default` "
            f"target sets, and USE_MACRO_RAM=1 in hw/rtl/ram_ss.sv"
        ) from None


async def preload_ram(dut, image="firmware.bin", addr=bootloader.RAM_BASE):
    """Write a RAM-linked image into the SRAM macros without using the UART.

    Returns the number of words written. Leaves the bank switch alone - the
    caller still boots through the bootloader.
    """
    words = bootloader.image_words(image)
    bootloader.check_image(words, addr)

    base = (addr - bootloader.RAM_BASE) // bootloader.WORD_BYTES
    lanes = ram_lane_arrays(dut)

    log.info(
        "preloading %s: %d bytes to %#010x (backdoor, no UART)",
        image, len(words) * bootloader.WORD_BYTES, addr,
    )

    for index, word in enumerate(words):
        for lane in range(RAM_LANES):
            bank, row = divmod(base + index, RAM_BANK_WORDS)
            lanes[4 * bank + lane][row].value = (word >> (8 * lane)) & 0xFF

    # Let the scheduled writes land before anything reads the array.
    await ClockCycles(dut.clk, 2)

    log.info("preloaded %d words", len(words))
    return len(words)


async def verify_ram(dut, words, addr=bootloader.RAM_BASE):
    """Read the macro arrays back and check them against `words`.

    Cheap - no simulated time - so the preload path keeps the same guarantee
    the UART path gets from its readback.
    """
    base = (addr - bootloader.RAM_BASE) // bootloader.WORD_BYTES
    lanes = ram_lane_arrays(dut)

    got = []
    for index in range(len(words)):
        value = 0
        for lane in range(RAM_LANES):
            bank, row = divmod(base + index, RAM_BANK_WORDS)
            value |= int(lanes[4 * bank + lane][row].value) << (8 * lane)
        got.append(value)

    complaint = bootloader.compare_words(words, got, addr)
    if complaint is not None:
        log.error(
            "preload verify failed: %s\n%s",
            complaint, bootloader.format_diff(words, got, addr),
        )
        raise AssertionError(f"preload verify failed: {complaint}")


def cpu_state(dut):
    """A snapshot of cpu_ss's bank switch and CPU handshake, or None.

    Only reachable when the target made signals public (--public-flat-rw, i.e.
    the `default` target). Returns None rather than raising so it can be called
    from an error path without masking the original failure.
    """
    try:
        cpu = dut.u_grouper_soc_dig_ss.u_cpu_ss
        state = {
            "bank_switch": int(cpu.bank_switch.value),
            "cpu_rst_n": int(cpu.cpu_rst_n.value),
            "trap": int(cpu.trap.value),
            "mem_valid": int(cpu.mem_valid.value),
            "mem_addr": int(cpu.mem_addr.value),
            "mem_la_addr": int(cpu.mem_la_addr.value),
            "mem_rdata": int(cpu.mem_rdata.value),
        }
    except (AttributeError, ValueError):
        return None

    # picorv32 internals. Worth the separate try: reg_pc is what says *where*
    # a trap happened, and irq_mask says whether an illegal instruction would
    # have been catchable as IRQ 1 or had to become a trap - it resets to all
    # ones, so anything faulting before start.S unmasks traps the core.
    try:
        core = cpu.u_cpu
        state.update({
            "reg_pc": int(core.reg_pc.value),
            "irq_mask": int(core.irq_mask.value),
            "irq_state": int(core.irq_state.value),
        })
    except (AttributeError, ValueError):
        pass

    return state


def log_cpu_state(dut, when):
    """Log a cpu_state() snapshot, if this target can see one."""
    state = cpu_state(dut)
    if state is None:
        log.debug("cpu state (%s): not visible - needs --public-flat-rw", when)
        return None

    extra = ""
    if "reg_pc" in state:
        extra = (f" reg_pc={state['reg_pc']:#010x} irq_mask={state['irq_mask']:#010x}"
                 f" irq_state={state['irq_state']}")

    log.debug(
        "cpu state (%s): bank_switch=%d cpu_rst_n=%d trap=%d mem_valid=%d "
        "mem_addr=%#010x mem_la_addr=%#010x mem_rdata=%#010x%s",
        when, state["bank_switch"], state["cpu_rst_n"], state["trap"],
        state["mem_valid"], state["mem_addr"], state["mem_la_addr"],
        state["mem_rdata"], extra,
    )
    return state


async def trace_memory_select(dut, cycles=24):
    """Log cpu_ss's memory decode cycle by cycle, from the bank switch on.

    The decode is what turns a fetch address into a ROM, RAM or AHB access
    (hw/rtl/cpu_ss.sv). When an image fails to boot after the switch this says
    whether the fetch was routed to RAM at all, what word address it presented,
    and what came back - which no amount of staring at reg_pc will tell you.
    """
    try:
        cpu = dut.u_grouper_soc_dig_ss.u_cpu_ss
        probes = {
            name: getattr(cpu, name)
            for name in ("bank_switch", "cpu_rst_n", "rom_sel", "ram_sel",
                         "ram_sel_r", "ram_read", "ram_addr", "ram_rdata",
                         "rom_rdata", "mem_la_read", "mem_rdata",
                         "ram_write", "ram_wdata", "mem_wstrb", "mem_addr",
                         "mem_la_addr")
        }
    except AttributeError as exc:
        log.debug("memory decode not visible (%s) - needs --public-flat-rw", exc)
        return

    # The bootloader still has to decode the 'B' and execute the store, which
    # takes longer than the byte did to arrive - so find the switch rather
    # than assuming it has already happened.
    for _ in range(20000):
        await RisingEdge(dut.clk)
        try:
            hit = int(probes["mem_addr"].value) == 0x7fff_fffc
        except ValueError:
            hit = False
        if hit or int(probes["bank_switch"].value) == 1:
            break
    else:
        log.error("bank_switch never went high - the bootloader did not take the 'B'")
        return

    log.debug("cycle-by-cycle memory decode from the bank switch:")
    for index in range(cycles):
        await RisingEdge(dut.clk)
        values = {}
        for name, handle in probes.items():
            try:
                values[name] = int(handle.value)
            except ValueError:       # x/z during reset
                values[name] = -1
        log.debug(
            "  %2d bank=%d rst_n=%d ram_sel=%d ram_sel_r=%d rd=%d wr=%d "
            "wstrb=%x ram_addr=%#05x ram_wdata=%#010x ram_rdata=%#010x "
            "mem_addr=%#010x la_addr=%#010x mem_rdata=%#010x",
            index, values["bank_switch"], values["cpu_rst_n"],
            values["ram_sel"], values["ram_sel_r"], values["ram_read"],
            values["ram_write"], values["mem_wstrb"], values["ram_addr"],
            values["ram_wdata"], values["ram_rdata"], values["mem_addr"],
            values["mem_la_addr"], values["mem_rdata"],
        )


def watch_bus_error(dut):
    """Report the AHB address phase that led to each bus error.

    A single-cycle snapshot is not enough: cpu_ss drives HADDR straight from
    picorv32's look-ahead address, so by the time HRESP comes back HADDR has
    already moved on to the next access. Keeping a few cycles of history is
    what shows which transfer actually failed, and whether HREADY stretched
    the address phase out from under it.
    """
    try:
        cpu = dut.u_grouper_soc_dig_ss.u_cpu_ss
        probes = {n: getattr(cpu, n) for n in
                  ("bus_error", "HADDR", "HTRANS", "HWRITE", "HREADY", "HRESP",
                   "ahb_sel", "ahb_sel_r", "mem_la_addr", "mem_addr")}
    except AttributeError:
        return

    async def run():
        history = []
        seen = 0
        while True:
            await RisingEdge(dut.clk)
            values = {}
            for name, handle in probes.items():
                try:
                    values[name] = int(handle.value)
                except ValueError:
                    values[name] = -1
            history.append((cocotb.utils.get_sim_time("ns"), values))
            if len(history) > 8:
                history.pop(0)

            if values["bus_error"] != 1:
                continue
            seen += 1
            if seen > 3:            # three is plenty to see the pattern
                continue

            log.info("BUS ERROR #%d - preceding AHB cycles:", seen)
            for when, past in history:
                log.info(
                    "    %9.0fns HADDR=%#010x HTRANS=%d HWRITE=%d HREADY=%d "
                    "HRESP=%d ahb_sel=%d/%d la_addr=%#010x mem_addr=%#010x",
                    when, past["HADDR"], past["HTRANS"], past["HWRITE"],
                    past["HREADY"], past["HRESP"], past["ahb_sel"],
                    past["ahb_sel_r"], past["mem_la_addr"], past["mem_addr"],
                )

    cocotb.start_soon(run())


def trace_uart_tx_edges(dut, count=40):
    """Log the next `count` edges on uart_tx with their times.

    Ground truth for when the DUT actually starts transmitting, independent of
    UartMonitor's own (baud-dependent) sampling.
    """
    async def run():
        last = None
        for n in range(count):
            await dut.uart_tx.value_change
            now = cocotb.utils.get_sim_time("ns")
            gap = "" if last is None else f" (+{now - last:.1f} ns)"
            log.info("uart_tx edge %d -> %s @%.1f ns%s",
                     n, dut.uart_tx.value, now, gap)
            last = now

    return cocotb.start_soon(run())


async def bootloader_boot(dut, on_sampled=None):
    """Swap the banks and reboot into the loaded image.

    Nothing comes back from this command directly: cpu_ss takes the write,
    holds the CPU in reset for a cycle and releases it with RAM mapped at zero,
    so the next thing on the UART is whatever the loaded image prints.

    The DUT acts on 'B' once it samples the stop bit, half a bit before this
    returns, and the image can be transmitting by then (job 10384: first start
    bit 3.9 us before the stop bit ended, at 19200). `on_sampled`, if given, is
    called at the middle of the stop bit, so the caller can retime the UART
    monitor before the image's first byte.
    """
    log.info("bank switch: rebooting into RAM (sending 'B', bit period %d ps)",
             RX_BIT_PS)
    frame = bootloader.frame_boot()
    if on_sampled is not None:
        # Start + 8 data bits + half the stop bit after the last byte begins.
        bits = 10 * (len(frame) - 1) + 9.5
        sampled_ps = round(bits * RX_BIT_PS)

        async def notify():
            await Timer(sampled_ps, unit="ps")
            on_sampled()

        cocotb.start_soon(notify())
    await uart_rx_send_bytes(dut, frame)
    log.info("bank switch: 'B' stop bit finished @%.1f ns (DUT sampled it ~%.1f ns earlier)",
             cocotb.utils.get_sim_time("ns"), RX_BIT_PS / 2000)

# --------------------------------------------------------------------------
# Bring-up
# --------------------------------------------------------------------------

def firmware_id():
    """What the build scripts recorded about the image in the ROM.

    build_fw.sh and build_bootloader.sh both drop fw_id.txt next to the
    code.hex that rom_ss loads, all resolved against the simulator's working
    directory.
    """
    try:
        with open("fw_id.txt") as handle:
            return handle.readline().strip()
    except FileNotFoundError:
        return ""


def report_firmware():
    """Log which firmware is in the ROM."""
    name = firmware_id()
    if name:
        log.info("TB_FIRMWARE: %s", name)
    else:
        log.warning("TB_FIRMWARE: unknown (fw_id.txt not found - was build_fw.sh run?)")


async def bring_up(dut):
    """Clock, reset, pad model and UART monitor. Returns (pads, uart)."""
    report_firmware()

    # Start the clock
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())

    dut.uart_rx.value = 1
    dut.gpio_in.value = 0

    dut.jtag_tms.value = 1
    dut.jtag_tdi.value = 0
    dut.jtag_tck.value = 0

    dut.async_rst_n.value = 1
    await Timer(1, unit="ns")
    dut.async_rst_n.value = 0
    # Give TCK edges while reset is held. The JTAG DTM resets asynchronously
    # from HRESETn, but in simulation its TCK-domain flops only take that reset
    # on an edge, and without one the first DMI access reports busy
    # (drive_qspi_dbg). test_hazard3.py's boot() does the same.
    for _ in range(4):
        await Timer(10, unit="ns")
        dut.jtag_tck.value = 1
        await Timer(10, unit="ns")
        dut.jtag_tck.value = 0
    await Timer(43, unit="ns")
    await RisingEdge(dut.clk)
    dut.async_rst_n.value = 1
    await RisingEdge(dut.clk)
    log.debug("reset released")

    pads = PadModel(dut)
    pads.start()

    uart = UartMonitor(dut)
    uart.start()

    if FW_TEST == "bus_fault":
        dut._fabric_errors = FabricErrorMonitor(dut)
        dut._fabric_errors.start()

    return pads, uart


class FabricErrorMonitor:
    """Every ERROR response on periph_ss's manager port, with the HREADY,
    HRESP and HRDATA of each data-phase cycle (sampled mid-cycle)."""

    def __init__(self, dut):
        self.p = dut.u_grouper_soc_dig_ss.u_periph_ss
        self.errors = []      # (addr, write, [(hready, hresp, hrdata), ...])

    def start(self):
        cocotb.start_soon(self._run())

    async def _run(self):
        p, dp, cycles = self.p, None, []
        while True:
            await FallingEdge(p.HCLK)
            ready = int(p.HREADY.value)
            if dp is not None:
                cycles.append((ready, int(p.HRESP.value), int(p.HRDATA.value)))
                if ready:
                    if any(c[1] for c in cycles):
                        self.errors.append((dp[0], dp[1], cycles))
                    dp, cycles = None, []
            if ready and (int(p.HTRANS.value) & 2):
                dp, cycles = (int(p.HADDR.value), int(p.HWRITE.value)), []


async def expect_test_result(uart, name, timeout_ms=SIM_TIMEOUT_MS):
    """Wait for the harness summary line and require a PASS."""
    line = await uart.wait_for("TEST_RESULT:", timeout_ms=timeout_ms)
    log.info("%s: %s", name, line)
    assert "PASS" in line, f"{name} reported {line!r}"

# --------------------------------------------------------------------------
# Tests
# --------------------------------------------------------------------------

# Firmware that needs the testbench to do something - drive a console, stream
# GPIO - has its own test below. Everything else only has to run to completion.
FW_TEST = os.environ.get("FW_TEST", "")
DRIVEN_FW = ("uart_echo", "gpio_echo", "qspi", "spi_m", "reset_inflight", "rom_oob", "bus_fault",
             "gpio_sync")

# Whether the ROM holds the bootloader rather than an application image, which
# is what the `boot` target builds. The file's presence and content is the
# signal, the same way cpu.trace tells soc_test whether a trace was recorded -
# so nothing has to pass the target name through to Python.
#
# It splits the tests cleanly in two: with the bootloader in ROM no application
# ever starts on its own, so every other test here would sit waiting for output
# that cannot arrive.
ROM_IS_BOOTLOADER = "bootloader" in firmware_id()

# Whether to skip the UART transfer and write the image into the SRAM macros
# directly. The `default` target drops ram_preload.txt in the work root,
# because that target is also the only one that passes verilator
# --public-flat-rw - without which the backdoor is not reachable at all. So the
# marker and the ability to act on it always arrive together.
RAM_PRELOAD = (
    os.path.exists("ram_preload.txt")
    or os.environ.get("RAM_PRELOAD", "") not in ("", "0")
)


async def settle(dut):
    """Advance to a clock edge before letting the regression end."""
    try:
        await with_timeout(RisingEdge(dut.clk), 10 * CLK_PERIOD_NS, "ns")
    except SimTimeoutError:
        log.debug("settle: no clock edge - ending without one")
    except Exception as exc: 
        log.debug("settle: %s", exc)


def soc_test(**kwargs):
    """cocotb.test plus instruction-trace handling.

    Writes the decoded listing after every test, and dumps the tail of it when
    one fails - which is the whole point of running with a trace, and is easy
    to forget to do by hand.

    Both are no-ops unless cpu.trace exists, so the `default` and `debug`
    targets are unaffected and nothing has to tell Python which target is
    running: the file's presence is the signal.

    It also ends every test on a clock edge - see settle().
    """
    def wrap(fn):
        @cocotb.test(**kwargs)
        @functools.wraps(fn)
        async def inner(dut):
            try:
                await fn(dut)
            except Exception:
                trace_decode.log_tail(TRACE_TAIL)
                raise
            finally:
                trace_decode.write_listing()
                await settle(dut)

        return inner

    return wrap


@soc_test(skip=not (ROM_IS_BOOTLOADER and RAM_PRELOAD))
async def test_preloaded_boot(dut):
    """The bank switch boots an image that was placed in RAM by the backdoor.

    The `default` target. Same ending as test_bootloader_load - greeting,
    'B', then the image has to report itself - but the image gets into RAM by
    a direct write to the SRAM macros instead of ~600 UART writes. That trades
    ~18 minutes of wall clock for a few seconds, at the cost of not exercising
    the bootloader's 'W' path, which the `boot` target still covers.
    """
    if ROM_BAUD != TX_BAUD:
        # The layout's ROM image (publish_layout_rom.sh): talk to it at its
        # own rate, and switch to the image's at the bank switch.
        set_uart_baud(ROM_BAUD)
    pads, uart = await bring_up(dut)
    watch_bus_error(dut)
    if os.environ.get("WAVE_WINDOW", "") not in ("", "0"):
        # Log the cycles around each bank switch; see wave_window.py.
        from hw.tb.top.wave_window import watch_bank_switches
        watch_bank_switches(dut)

    await uart.wait_for(bootloader.GREETING)

    words = bootloader.image_words("firmware.bin")
    await preload_ram(dut)
    await verify_ram(dut, words)

    # Independent check of the preload. verify_ram reads back through the same
    # VPI handles it wrote, so it cannot detect the handles resolving somewhere
    # other than where the CPU reads - all four lanes landing on one macro, for
    # instance. Asking the bootloader to read the words back exercises the real
    # functional path: a load through cpu_ss, ram_ss and the macro read port.
    probe = min(8, len(words))
    uart.drain_bytes()
    with uart.binary_mode():
        await uart_rx_send_bytes(
            dut, bootloader.frame_read(bootloader.RAM_BASE, probe)
        )
        raw = await uart.recv_bytes(bootloader.read_response_len(probe))

    through_cpu = bootloader.parse_words(raw, probe)
    complaint = bootloader.compare_words(words[:probe], through_cpu,
                                         bootloader.RAM_BASE)
    if complaint is not None:
        log.error(
            "the CPU does not see the preloaded image: %s\n%s",
            complaint,
            bootloader.format_diff(words[:probe], through_cpu, bootloader.RAM_BASE),
        )
        raise AssertionError(
            f"preload did not reach the memory the CPU reads: {complaint}"
        )
    log.info("preload confirmed through the CPU read path (%d words)", probe)

   # log_cpu_state(dut, "before bank switch")
    if ROM_BAUD != TX_BAUD:
        # The image can start sending before the 'B' stop bit ends, so the
        # monitor moves to its rate as soon as the DUT has sampled that bit.
        await bootloader_boot(dut, on_sampled=lambda: set_uart_baud(TX_BAUD, rx=False))
        set_uart_baud(TX_BAUD, tx=False)
    else:
        await bootloader_boot(dut)

    # Debug the bank switch
    await trace_memory_select(dut, cycles=48)

    # Debug + logging
    previous = 0
    for cycles in (2, 4, 8, 16, 32, 64, 256, 1024):
        await ClockCycles(dut.clk, cycles - previous)
        previous = cycles
        log_cpu_state(dut, f"+{cycles} clk after bank switch")

    # Driven firmware is handed to its driver here rather than being expected
    # to report on its own - see score_firmware(). BOOT_TIMEOUT_MS still bounds
    # the self-reporting case, where the image only has to reach its first
    # print.
    try:
        await score_firmware(dut, pads, uart, timeout_ms=BOOT_TIMEOUT_MS)
    except AssertionError:
        log_cpu_state(dut, "at timeout")
        raise


@soc_test(skip=not ROM_IS_BOOTLOADER or RAM_PRELOAD or os.path.exists("psram_boot.txt"))
async def test_bootloader_load(dut):
    """The ROM bootloader loads an image into RAM over the UART and runs it.

    The `boot` target of hw/tb/top/grouper_soc_directed.core: the ROM holds
    sw/boot/bootloader.c and build_fw.sh has published a RAM-linked
    firmware.bin next to it. This is the only way to run firmware bigger than
    the 1 KiB ROM, so it exercises the whole path - greeting, write, readback,
    bank switch, and then the loaded image proving itself exactly as it would
    if it had booted from ROM.

    A readback failure and a boot failure mean different things, so they are
    separated: the first says the link dropped something, the second says the
    image or the bank switch is wrong.
    """
    pads, uart = await bring_up(dut)

    # The bootloader prints this once its UART is up and it is ready for a
    # command. Sending before it appears would be dropped.
    await uart.wait_for(bootloader.GREETING)

    await load_firmware(dut, uart, verify=True)
    await bootloader_boot(dut)

    await score_firmware(dut, pads, uart)


# The psram_boot target drops psram_boot.txt in the work root: the image is
# linked for the PSRAM (build_fw.sh --link psram) and booted from there.
PSRAM_BOOT = os.path.exists("psram_boot.txt")


async def psram_boot(dut, uart, image="firmware.bin"):
    """Boot a PSRAM-linked image through the unmodified ROM bootloader.

    See "Booting an image from the PSRAM" in hw/tb/tb_utils/bootloader.py: the
    host brings the QSPI and PSRAM up with 'W' writes, loads the image into the
    window (each word a real QPI write to the PSRAM model), writes a jump to the
    window at RAM word 0 and sends 'B'. Returns the image's word count.
    """
    for addr, words in bootloader.psram_bringup():
        await bootloader_write(dut, uart, addr, words, verify=False)
    uart.drain_bytes()
    with uart.binary_mode():
        await uart_rx_send_bytes(dut, bootloader.frame_read(bootloader.QSPI_STATUS, 1))
        raw = await uart.recv_bytes(bootloader.read_response_len(1))
    status = bootloader.parse_words(raw, 1)[0]
    complaint = bootloader.psram_status_ok(status)
    assert complaint is None, complaint
    log.info("PSRAM in QPI mode (QSPI STATUS %#x)", status)

    words = bootloader.image_words(image)
    bootloader.check_psram_image(words)
    log.info("loading %s: %d bytes into the PSRAM window at %#010x",
             image, len(words) * bootloader.WORD_BYTES, bootloader.QSPI_MEM_BASE)
    for start, chunk in bootloader.chunks(words, LOAD_CHUNK_WORDS):
        await bootloader_write(
            dut, uart, bootloader.QSPI_MEM_BASE + start * bootloader.WORD_BYTES, chunk)
    await bootloader_write(dut, uart, bootloader.RAM_BASE, bootloader.jump_stub())
    await bootloader_boot(dut)
    return len(words)


@soc_test(skip=not (ROM_IS_BOOTLOADER and PSRAM_BOOT))
async def test_psram_boot(dut):
    """An image linked for the PSRAM boots from it, with the ROM unchanged.

    The `psram_boot` target. The image's own checks run with its code and
    read-only data fetched from the PSRAM model through the QSPI window; this
    also checks on the device side that the CPU fetched from where the image
    was loaded, starting at reset_vec.
    """
    pads, uart = await bring_up(dut)
    psram = PsramPadSlave(dut, pads, **QSPI_SPI_PINS).start()
    await uart.wait_for(bootloader.GREETING)

    words = await psram_boot(dut, uart)
    loaded = len(psram.transactions)
    await expect_test_result(uart, FW_TEST or "firmware")
    psram.stop()
    psram.device.check_termination()

    after = psram.transactions[loaded:]
    fetches = [t for t in after if t["opcode"] == PSRAM_FAST_READ_QUAD]
    assert fetches, "nothing was read from the PSRAM after the bank switch"
    assert fetches[0]["address"] == 0, (
        f"first fetch after the bank switch was at {fetches[0]['address']:#x}, not reset_vec")
    top = words * bootloader.WORD_BYTES
    assert all(t["address"] < top for t in fetches), "fetch outside the loaded image"
    assert {t["opcode"] for t in after} <= {PSRAM_FAST_READ_QUAD}, "the image wrote to the PSRAM"
    log.info("PSRAM boot: %d reads from the PSRAM after the bank switch", len(fetches))


@soc_test(skip=FW_TEST in DRIVEN_FW or ROM_IS_BOOTLOADER or PSRAM_BOOT)
async def test_firmware_runs(dut):
    """Any self-checking firmware reaches TEST_RESULT: PASS.

    The default for every test in sw/tests that uses the g_test_* harness.
    Select one with FW_TEST, e.g. FW_TEST=fibonnaci. Skipped for firmware that
    needs stimulus, which would otherwise sit here until the timeout.
    """
    _, uart = await bring_up(dut)
    await expect_test_result(uart, FW_TEST or "firmware")


# --------------------------------------------------------------------------
# Stimulus drivers
# --------------------------------------------------------------------------
#
# Firmware that needs the testbench to do something lives here rather than
# inside a single cocotb test, because there are two ways to arrive at a
# running image:
#
#   fw_rom/debug/trace   the application is in the ROM and runs from reset, so
#                        the per-firmware tests below drive it directly.
#   default/boot         the ROM holds the bootloader, and an application only
#                        starts part way through test_preloaded_boot /
#                        test_bootloader_load, after the bank switch.
#
# Both paths score the same image, so each driver is written once and called
# from either. Before this split the bootloader paths ended in a bare
# expect_test_result(), which no driven firmware can ever satisfy: uart_echo
# sits in g_getline() and gpio_echo sits in its echo loop, so neither reaches
# TEST_RESULT without stimulus, and the leg failed on the boot timeout.


async def drive_uart_echo(dut, uart):
    """The interactive echo firmware (sw/tests/test_uart_echo.c).

    Replaces the two `uart_rx_send` bursts that grouper_soc_hello_tb.sv keys
    off uart_tx newlines. Keying off the prompt text instead of a newline
    count is what makes this robust: the firmware can print as much as it
    likes before asking, and the testbench still waits for the right moment.
    """
    # The firmware prints no prompt - it starts reading immediately after the
    # harness banner, so that is the sync point.
    await uart.wait_for("TEST_BEGIN: uart_echo")
    await uart_rx_send_str(dut, "World\n")

    await uart.wait_for("Hello World!")
    await uart_rx_send_str(dut, "exit\n")

    await uart.wait_for("Bye!")

    await expect_test_result(uart, "uart_echo")


async def drive_gpio_patterns(dut, pads, uart):
    """Stream GPIO patterns at the CPU and score what it echoes back.

    The firmware drives the high byte with whatever it reads on the low byte
    (sw/tests/test_gpio_echo.c). Each pattern is held until the echo appears,
    so nothing is dropped and the check is exact rather than statistical.
    """
    # The firmware writes the pad-electrical registers before it starts.
    await uart.wait_for("GPIO_ECHO_READY")

    # Checked here rather than in its own test: booting the SoC costs ~17 ms
    # of simulated time, and this needs no stimulus of its own.
    check_pad_config(dut)

    log.info("firmware ready, streaming %d patterns", GPIO_ECHO_COUNT)

    patterns = pattern_stream()

    for i, pattern in enumerate(patterns):
        pads.set_pads(pattern, mask=IN_PADS)

        expected = (pattern << 8) & OUT_PADS

        async def echoed():
            while (int(dut.gpio_out.value) & OUT_PADS) != expected:
                await ClockCycles(dut.clk, 1)

        try:
            await with_timeout(echoed(), 200, "us")
        except SimTimeoutError:
            got = (int(dut.gpio_out.value) & OUT_PADS) >> 8
            raise AssertionError(
                f"pattern {i + 1}/{len(patterns)}: drove 0x{pattern:02x} on pads "
                f"7:0, firmware echoed 0x{got:02x} on pads 15:8"
            )

        log.debug("pattern %2d/%d: 0x%02x echoed", i + 1, len(patterns), pattern)

    log.info("all %d patterns echoed correctly", len(patterns))

    await uart.wait_for("GPIO_ECHO_DONE")
    await expect_test_result(uart, "gpio_echo")


async def qspi_capture(coro, what, timeout_ms=SIM_TIMEOUT_MS):
    try:
        return await with_timeout(coro, timeout_ms, "ms")
    except SimTimeoutError:
        raise AssertionError(f"no QSPI traffic for {what} within {timeout_ms} ms "
                             f"(was the driver started after the firmware sent it?)") from None


async def drive_qspi(dut, uart):
    """Verify CPU-driven QSPI traffic reaches the external pads."""

    # First transaction from test_qspi.c: bare 0x35 command in single-bit SPI mode.
    # Bounded: a driver started after the firmware's first transaction would
    # otherwise wait for a chip select that never comes, forever (a gate-level
    # run once sat 13 hours past the firmware's own PASS).
    opcode = await qspi_capture(capture_single_spi_byte(dut), "the single-bit 0x35 command")
    log.info("QSPI single-bit command: 0x%02x", opcode)
    assert opcode == 0x35

    # Second transaction: A5 + 123456 + 11223344 in quad mode.
    # AHB byte lane 0 is the lowest addressed byte, so the QSPI wire bytes are
    # 44 33 22 11 while each byte remains MSB-first on SIO[3:0].
    groups = await qspi_capture(capture_quad_transaction(dut, groups=16), "the quad A5 transaction")
    log.info("QSPI quad groups: %s", " ".join(f"{x:x}" for x in groups))

    expected = [
        0xA, 0x5,                                # opcode A5
        0x1, 0x2, 0x3, 0x4, 0x5, 0x6,          # address 123456
        0x4, 0x4, 0x3, 0x3, 0x2, 0x2, 0x1, 0x1,  # data 11223344 -> 44 33 22 11
    ]

    assert groups == expected, f"QSPI transaction mismatch: got {groups}, expected {expected}"

    await uart.wait_for("QSPI_TRANSACTION_DONE")
    await expect_test_result(uart, "qspi")

async def drive_qspi_mem(dut, pads, uart):
    """sw/tests/test_qspi_mem.c: the CPU reaches an APS6404L only through the QSPI memory window.

    The firmware checks its own read-back; this checks the device side, so a
    controller that read back what it wrote while putting it at the wrong
    PSRAM address, or in the wrong byte order, still fails.
    """
    psram = PsramPadSlave(dut, pads, **QSPI_SPI_PINS).start()
    await uart.wait_for("QSPI_MEM_DONE")
    await expect_test_result(uart, "qspi_mem")
    psram.stop()
    psram.device.check_termination()

    mem = psram.device.memory
    def word(addr):
        return int.from_bytes(bytes(mem.get(addr + i, 0) for i in range(4)), "little")
    expected = {0x100 + 4 * i: 0xA5000000 | (i * 0x00010203) for i in range(4)}
    expected.update({0x200: 0x44332211, 0x204: 0xCAFEBEEF, 0x7FFFFC: 0x5A5A1234})
    for addr, value in expected.items():
        assert word(addr) == value, (
            f"PSRAM 0x{addr:06x} holds 0x{word(addr):08x}, expected 0x{value:08x}")

    # QPI only (tCEM): Enter Quad Mode once, then Fast Read Quad and Write.
    assert psram.transactions[0]["opcode"] == 0x35, "first command is not Enter Quad Mode"
    assert psram.device.qpi_mode
    opcodes = sorted({t["opcode"] for t in psram.transactions})
    assert set(opcodes) <= {0x35, 0xEB, APS_OP_WRITE}, f"unexpected opcodes {opcodes}"
    log.info("QSPI window: %d PSRAM transactions over %d CS# windows, %d SCK cycles; opcodes %s",
             len(psram.transactions), psram.cs_windows, psram.sck_cycles,
             " ".join(f"0x{o:02x}" for o in opcodes))


QSPI_MEM = 0x8002_0000          # AHB_QSPI_MEM_BASE
QSPI_REGS = 0x8000_5000         # AHB_QSPI_BASE
PSRAM_FAST_READ_QUAD = 0xEB


def psram_word(psram, addr):
    mem = psram.device.memory
    return int.from_bytes(bytes(mem.get(addr + i, 0) for i in range(4)), "little")


async def drive_qspi_xip(dut, pads, uart):
    """sw/tests/test_qspi_xip.c: Hazard3 runs a routine copied into the PSRAM.

    The firmware checks the routine's result; this checks the device side:
    the code was fetched with Fast Read Quad from where it was copied, and at
    least one fetch transaction streamed more than one word.
    """
    xip_offset, xip_end = 0x1000, 0x1000 + 0x100
    psram = PsramPadSlave(dut, pads, **QSPI_SPI_PINS)
    # Warm start: the PSRAM is still in QPI from before a reset that did not
    # power it down. qspi_psram_enter_qpi() has to exit QPI (0xF5, decoded as
    # a QPI command) before the single-bit 0x35, and the rest then runs as
    # from cold. The other QSPI legs start the PSRAM in SPI mode.
    psram.device.qpi_mode = True
    psram.start()
    line = await uart.wait_for("xip:")
    log.info("%s", line.strip())
    await uart.wait_for("QSPI_XIP_DONE")
    await expect_test_result(uart, "qspi_xip")
    first = [t["opcode"] for t in psram.transactions[:2]]
    assert first == [0xF5, 0x35], f"warm start: first PSRAM commands {[hex(o) for o in first]}, not Exit then Enter Quad Mode"
    psram.stop()
    psram.device.check_termination()

    fetches = [t for t in psram.transactions
               if t["opcode"] == PSRAM_FAST_READ_QUAD and xip_offset <= t["address"] < xip_end]
    assert fetches, "no PSRAM reads from the routine's address range"
    longest = max(len(t["read"]) for t in fetches)
    assert longest > 4, f"no streamed fetch: longest fetch read {longest} bytes"
    opcodes = {t["opcode"] for t in psram.transactions}
    assert opcodes <= {0xF5, 0x35, PSRAM_FAST_READ_QUAD, APS_OP_WRITE}, f"unexpected opcodes {opcodes}"
    log.info("QSPI XIP: %d fetch transactions from the routine, longest %d bytes",
             len(fetches), longest)


async def drive_qspi_bench(dut, pads, uart):
    """sw/tests/test_qspi_bench.c: the same routines timed from RAM and from the
    PSRAM. The firmware checks the results and prints the cycle counts (logged
    with the UART output); this attaches the PSRAM."""
    psram = PsramPadSlave(dut, pads, **QSPI_SPI_PINS).start()
    await expect_test_result(uart, "qspi_bench", timeout_ms=60)
    psram.stop()


async def drive_power_modes(dut, uart):
    """sw/tests/test_power_modes.c: every load starts on its letter and stops on the next."""
    await uart.wait_for("power:")
    for mode in "iamrwi":
        await uart_rx_send_str(dut, mode)
        await uart.wait_for(f"mode {mode}")
        await Timer(300, unit="us")
    await uart_rx_send_str(dut, "x")
    await expect_test_result(uart, "power_modes")


async def drive_soak(dut, uart):
    """sw/tests/test_soak.c: its lines against the checker the bench uses."""
    from sw.bringup.soak import golden
    for n in range(6):
        await uart.wait_for(f"SOAK {n} {golden(n):08x}")


async def drive_qspi_pmod(dut, pads, uart):
    """sw/tests/test_qspi_pmod.c: the Tiny Tapeout QSPI PMOD's flash and PSRAM on
    one bus. The firmware checks what it reads; this checks what the devices
    hold, and that nothing fought over the bus."""
    pmod = QspiPmod(dut, pads).start()
    await expect_test_result(uart, "qspi_pmod")
    pmod.stop()
    sector, words = 0x3FF000, [0xC0DE1200 + i * 0x01010101 for i in range(4)]
    assert not pmod.errors, pmod.errors
    assert not pmod.flash.errors, pmod.flash.errors
    assert [pmod.flash.word(sector + 4 * i) for i in range(5)] == words + [0xFFFFFFFF]
    assert pmod.flash.erased == {sector >> 12}, "erased more than the test sector"
    mem = pmod.ram_a.memory
    assert [int.from_bytes(bytes(mem[0x100 + 4 * i + b] for b in range(4)), "little")
            for i in range(4)] == words
    pmod.ram_a.check_termination()
    assert not pmod.ram_b.transactions
    log.info("QSPI PMOD: %d flash commands, %d PSRAM transactions, no contention",
             len(pmod.flash.commands), len(pmod.ram_a.transactions))


async def drive_qspi_dbg(dut, pads, uart):
    """sw/tests/test_qspi_dbg.c: the debugger reads and writes the QSPI window
    through Hazard3's System Bus Access, while the CPU runs and while halted."""
    pattern, flag, word1, word2 = 0x100 * 4, 0x180 * 4, 0x181 * 4, 0x182 * 4
    flag1, flag2 = 0xD0D0F1A9, 0xD0D0F1AA
    ctrl_quad = 1 << 2
    status_cfg_err = 1 << 4

    for sig in (dut.jtag_tck, dut.jtag_tms, dut.jtag_tdi):
        sig.value = 0
    psram = PsramPadSlave(dut, pads, **QSPI_SPI_PINS).start()
    jtag = Jtag(dut)

    async def sba_read(addr):
        value = await jtag.sba_read(addr)
        assert await jtag.sba_check() == 0, f"sberror reading {addr:#x}"
        return value

    async def sba_write(addr, value):
        await jtag.sba_write(addr, value)
        assert await jtag.sba_check() == 0, f"sberror writing {addr:#x}"

    # Phase 1: the CPU is polling the flag in the PSRAM.
    await uart.wait_for("QSPI_DBG_PHASE1")
    await jtag.open_dm()
    assert await jtag.status(ALLRUNNING), "hart not running in phase 1"
    for i in range(4):
        got = await sba_read(QSPI_MEM + pattern + 4 * i)
        want = (0x600DF00D + i * 0x01010101) & 0xFFFFFFFF
        assert got == want, f"SBA read of pattern word {i}: {got:#010x}, expected {want:#010x}"
    await sba_write(QSPI_MEM + word1, 0x5EED0001)
    await sba_write(QSPI_MEM + flag, flag1)
    log.info("QSPI debug: SBA read and write of the window while the CPU polls it")

    # Phase 2: halted.
    await uart.wait_for("QSPI_DBG_PHASE2")
    await jtag.halt()
    assert await sba_read(QSPI_MEM + pattern) == 0x600DF00D
    await sba_write(QSPI_MEM + word2, 0x5EED0002)
    assert await sba_read(QSPI_MEM + word2) == 0x5EED0002

    # Make the window refuse the access (PSRAM at CLKDIV 1): the AHB ERROR
    # reaches the debugger as sberror = 2 (bad address), not a hang.
    ctrl = await sba_read(QSPI_REGS + 0x00)
    assert ctrl == ctrl_quad, f"CTRL = {ctrl:#x}"
    before = len(psram.transactions)
    await sba_write(QSPI_REGS + 0x00, ctrl_quad | (1 << 8))
    await jtag.sba_read(QSPI_MEM + pattern)
    assert await jtag.sba_check() == 2, "refused window read did not set sberror"
    assert len(psram.transactions) == before, "refused window read reached the PSRAM"
    await jtag.sba_clear_error()
    assert await jtag.sba_check() == 0
    await sba_write(QSPI_REGS + 0x00, ctrl)
    status = await sba_read(QSPI_REGS + 0x08)
    assert status & status_cfg_err, f"STATUS {status:#x}: CFG_ERR not set by the refused read"
    await sba_write(QSPI_REGS + 0x08, status_cfg_err)
    assert not (await sba_read(QSPI_REGS + 0x08)) & status_cfg_err
    log.info("QSPI debug: refused window read gave sberror 2 and CFG_ERR")

    await sba_write(QSPI_MEM + flag, flag2)
    await jtag.resume()

    await uart.wait_for("QSPI_DBG_DONE")
    await expect_test_result(uart, "qspi_dbg")
    psram.stop()
    psram.device.check_termination()
    assert psram_word(psram, word1) == 0x5EED0001
    assert psram_word(psram, word2) == 0x5EED0002
    assert psram_word(psram, flag) == flag2


async def drive_spi_m(dut, pads, uart):
    """Run sw/tests/test_spi_m.c against an APS6404L model on the pads.

    The firmware is self-checking - it reads back what it wrote and reports
    through the usual TEST_RESULT line. What this adds is the other side of
    the wire: a real device model, so the checks below are against what an
    APS6404L would actually have seen and returned rather than against a
    loopback. That is what makes it evidence for GRPR-SPIM-004.
    """
    psram = PsramPadSlave(dut, pads).start()

    await uart.wait_for("SPI_M_TRANSACTION_DONE")
    await expect_test_result(uart, "spi_m")

    psram.stop()

    # Datasheet section 8.6: every read and write must end on a byte boundary
    # with CE# raised immediately after.
    psram.device.check_termination()

    opcodes = [record["opcode"] for record in psram.transactions]
    log.info("APS6404L saw: %s", " ".join(f"0x{op:02x}" for op in opcodes))

    # The firmware's sequence: Reset Enable, Reset, Write, Read, Fast Read.
    assert opcodes == [
        APS_OP_RESET_EN, APS_OP_RESET,
        APS_OP_WRITE, APS_OP_READ, APS_OP_FAST_READ,
    ], f"unexpected APS6404L command sequence: {opcodes}"

    payload = bytes((0xDE, 0xAD, 0xBE, 0xEF))
    address = 0x012345

    written = psram.device.last(APS_OP_WRITE)
    assert written["address"] == address, (
        f"write went to 0x{written['address']:06x}, expected 0x{address:06x}"
    )
    assert written["written"] == payload, (
        f"device received {written['written'].hex()}, expected {payload.hex()}"
    )

    # The model's own memory is the independent check that the address phase
    # and the data phase agreed.
    assert psram.device.read_memory(address, len(payload)) == payload

    for opcode in (APS_OP_READ, APS_OP_FAST_READ):
        record = psram.device.last(opcode)
        assert record["address"] == address, (
            f"0x{opcode:02x} read from 0x{record['address']:06x}, "
            f"expected 0x{address:06x}"
        )
        assert record["read"].startswith(payload), (
            f"0x{opcode:02x} returned {record['read'].hex()}, "
            f"expected it to start with {payload.hex()}"
        )

    log.info("APS6404L: %d SCK cycles over %d CS# windows",
             psram.sck_cycles, psram.cs_windows)

    # One window per transaction, and every phase exactly 8 SCK per byte
    # (GRPR-SPIM-016) with no stray edges: two bare commands, then
    # command+address+data twice, then the same again with the 8 wait cycles
    # 'h0B requires.
    expected_cycles = (
        8 + 8
        + (8 + 24 + 8 * len(payload))
        + (8 + 24 + 8 * len(payload))
        + (8 + 24 + APS_FAST_READ_WAIT + 8 * len(payload))
    )
    assert psram.cs_windows == len(opcodes), (
        f"{psram.cs_windows} CS# windows for {len(opcodes)} transactions"
    )
    assert psram.sck_cycles == expected_cycles, (
        f"{psram.sck_cycles} SCK cycles, expected {expected_cycles}"
    )


async def drive_reset_inflight(dut, pads, uart):
    """Run sw/tests/test_reset_inflight.c against an APS6404L model (#44).

    Round 1 of the firmware puts a 32-bit SPI master DATA store in flight as
    the bank switch resets the CPU; round 2 sends what that store pushed to
    the PSRAM and reads it back. The firmware checks the read-back; this
    checks the same bytes on the wire, independently of the CPU.
    """
    psram = PsramPadSlave(dut, pads).start()
    await expect_test_result(uart, "reset_inflight")
    psram.stop()
    psram.device.check_termination()

    written = psram.device.last(APS_OP_WRITE)
    assert written is not None, "the APS6404L saw no write"
    expected = bytes((0xAA, 0xBB, 0xCC, 0xDD))
    assert written["written"] == expected, (
        f"the in-flight store pushed {written['written'].hex()}, "
        f"expected {expected.hex()}"
    )


ROM_WINDOW_WORDS = 256   # cpu_ss ROM_ADDR_WIDTH = 8


async def drive_rom_oob(dut, uart):
    """Check sw/tests/test_rom_oob.c's CRC of the ROM window (#53).

    The firmware tries to overwrite the ROM, then prints a CRC-32 of all 256
    words of the window. rom_ss must return the image (boot.hex, as loaded by
    $readmemh) followed by zeros, whatever was written.
    """
    import zlib

    # RTL runs get boot.hex in the work root from the build_bootloader hook.
    # A gate-level run has none: its ROM is the image hardened into the
    # netlist, which is the committed sw/boot/boot.hex (#50).
    path = "boot.hex"
    if not os.path.exists(path):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..",
                            "sw", "boot", "boot.hex")
    with open(path) as handle:
        image = [int(line, 16) for line in handle if line.strip()]
    assert len(image) < ROM_WINDOW_WORDS, (
        f"the image fills the ROM window ({len(image)} words): nothing to test"
    )
    words = image + [0] * (ROM_WINDOW_WORDS - len(image))
    expected = zlib.crc32(b"".join(w.to_bytes(4, "little") for w in words))

    line = await uart.wait_for("rom_crc:")
    got = int(line.split("rom_crc:")[1].split()[0], 16)
    await expect_test_result(uart, "rom_oob")
    assert got == expected, (
        f"ROM window CRC {got:08x}, expected {expected:08x}: the {len(image)}-word "
        f"image followed by {ROM_WINDOW_WORDS - len(image)} zero words"
    )


async def drive_bus_fault(dut, uart):
    """sw/tests/test_bus_fault.c (V-IC-CHK-006): the firmware sees the access
    faults; here the bus must show the two-cycle ERROR with HRDATA = 0xBAADBEEF
    (GRPR-IC-004/005), and nothing else may error."""
    await expect_test_result(uart, "bus_fault")
    errors = dut._fabric_errors.errors
    got = [(a, w) for a, w, _ in errors]
    assert got == [(0x8000_2000, 0), (0x8000_8000, 1)], (
        f"ERROR responses at {[(hex(a), w) for a, w in got]}, expected a read of "
        f"0x80002000 and a write of 0x80008000"
    )
    for addr, write, cycles in errors:
        shape = [(r, e) for r, e, _ in cycles]
        assert shape == [(0, 1), (1, 1)], (
            f"{addr:#x}: data phase {shape}, expected the two-cycle ERROR [(0, 1), (1, 1)]"
        )
        if not write:
            data = [d for _, _, d in cycles]
            assert all(d == 0xBAAD_BEEF for d in data), (
                f"{addr:#x}: HRDATA {[hex(d) for d in data]} in the ERROR, expected 0xbaadbeef"
            )


async def drive_gpio_sync(dut, pads, uart):
    """sw/tests/test_gpio_sync.c: V-GPIO-STM-001/CHK-001, V-CRG-CHK-005.

    Each change is made at a random point in the clock period (never on an
    edge) and timed at gpio_in_dig, the value GPIO_IN reads (it is
    combinational from there to HRDATA). A bypassed pad (0-3) must show it
    before the next clock edge; a synchronised one (15-18) must not show it
    after the first edge and must show it after the second.
    """
    import random

    rng = random.Random(1217)
    bypass, synced = list(range(0, 4)), list(range(15, 19))
    await uart.wait_for("gpio_sync: ready")
    await ClockCycles(dut.clk, 4)
    phases = set()
    for n in range(64):
        pad = (bypass + synced)[n % 8]
        await RisingEdge(dut.clk)
        period_ps = int(CLK_PERIOD_NS * 1000)
        frac = rng.randint(1, period_ps // 100 - 1) * 100        # 100 ps grid (sim precision), never on an edge
        phases.add(frac * 10 // period_ps)                      # tenth of the period
        await Timer(frac, unit="ps")
        new = 1 - ((int(dut.gpio_in.value) >> pad) & 1)
        pads.set_pads(new << pad, 1 << pad)
        pads.apply_now()
        await Timer(100, unit="ps")
        seen = []
        for _ in range(3):
            seen.append((int(dut.gpio_in_dig.value) >> pad) & 1)
            await RisingEdge(dut.clk)
            await Timer(100, unit="ps")
        seen.append((int(dut.gpio_in_dig.value) >> pad) & 1)
        # seen[k]: after k clock edges
        if pad in bypass:
            assert seen[0] == new, f"pad {pad} (bypassed): GPIO_IN did not follow at once ({seen})"
        else:
            assert seen[:2] == [1 - new, 1 - new] and seen[2] == new, (
                f"pad {pad} (synchronised): GPIO_IN after 0/1/2/3 edges {seen}, expected the "
                f"new value {new} from the second edge"
            )
    assert len(phases) >= 8, f"changes landed in only {len(phases)} tenths of the clock period"
    # Park the pattern the firmware checks.
    pads.set_pads(0xA | (0x5 << 15), 0xF | (0xF << 15))
    pads.apply_now()
    await ClockCycles(dut.clk, 4)
    await uart_rx_send_str(dut, "x")
    await expect_test_result(uart, "gpio_sync")


async def loop_spi(dut, pads):
    """Wire the chip's SPI master pads to its own SPI slave pads, and ATTN to a
    GPIO interrupt pad: 4-6 -> 0-2, 3 -> 7, 15 -> 16. Undriven lines read 1."""
    wires = ((4, 0), (5, 1), (6, 2), (3, 7), (15, 16))
    ss_was, since_ss, worst = 1, None, None
    while True:
        await RisingEdge(dut.clk)
        out, oe = int(dut.gpio_out.value), int(dut.gpio_oe.value)
        # GRPR-SPIS-114: from SS rising on the chip's pad 0 input to pad 3
        # (MISO) no longer driven, through the real synchroniser and pad mux.
        ss = int(dut.gpio_in.value) & 1
        if since_ss is not None:
            since_ss += 1
            if not (oe >> 3) & 1:
                assert since_ss <= MISO_RELEASE_CLKS, (
                    f"MISO released {since_ss} clocks after SS rose (limit {MISO_RELEASE_CLKS})")
                if worst is None or since_ss > worst:
                    worst = since_ss
                    dut._log.info("SPI slave released MISO %d clocks after SS rose", worst)
                since_ss = None
            elif since_ss > MISO_RELEASE_CLKS:
                raise AssertionError(f"MISO still driven {since_ss} clocks after SS rose")
        if ss and not ss_was and (oe >> 3) & 1:
            since_ss = 0
        ss_was = ss
        for src, dst in wires:
            level = (out >> src) & 1 if (oe >> src) & 1 else 1
            pads.set_pads(level << dst, 1 << dst)


async def drive_irq_sources(dut, pads, uart):
    """sw/tests/test_irq_sources.c: raise the UART events, then say so on pad 17.

    The firmware cannot look for itself: reading the UART's STATUS would clear
    the error flag under test.
    """
    cocotb.start_soon(loop_spi(dut, pads))
    await uart.wait_for("irq_sources: send")
    await uart_rx_send(dut, "A")
    for bit in (0, 1, 0, 1, 0, 1, 0, 1, 0, 0):      # 'U' with its stop bit low
        dut.uart_rx.value = bit
        await Timer(RX_BIT_PS, unit="ps")
    dut.uart_rx.value = 1
    await Timer(2 * RX_BIT_PS, unit="ps")
    pads.set_pads(1 << 17, 1 << 17)
    await expect_test_result(uart, "irq_sources")


async def score_firmware(dut, pads, uart, timeout_ms=SIM_TIMEOUT_MS):
    """Score whatever image is running now.

    Driven firmware gets the stimulus it is waiting for; everything else only
    has to reach TEST_RESULT on its own. This is the single place that knows
    which is which, so the ROM-boot tests below and the two bootloader tests
    above agree on how a given FW_TEST is judged.

    timeout_ms applies only to the self-reporting case - a driven image is
    paced by its own handshake, and each driver sets whatever bound it needs.
    """
    if FW_TEST == "uart_echo":
        await drive_uart_echo(dut, uart)
    elif FW_TEST == "uart_irq":
        await uart.wait_for("irq: send")
        await uart_rx_send_str(dut, "IRQ!")
        await expect_test_result(uart, FW_TEST, timeout_ms=timeout_ms)
    elif FW_TEST == "gpio_echo":
        await drive_gpio_patterns(dut, pads, uart)
    elif FW_TEST == "qspi":
        await drive_qspi(dut, uart)
    elif FW_TEST == "qspi_mem":
        await drive_qspi_mem(dut, pads, uart)
    elif FW_TEST == "qspi_xip":
        await drive_qspi_xip(dut, pads, uart)
    elif FW_TEST == "power_modes":
        await drive_power_modes(dut, uart)
    elif FW_TEST == "soak":
        await drive_soak(dut, uart)
    elif FW_TEST == "qspi_pmod":
        await drive_qspi_pmod(dut, pads, uart)
    elif FW_TEST == "qspi_dbg":
        await drive_qspi_dbg(dut, pads, uart)
    elif FW_TEST == "qspi_bench":
        await drive_qspi_bench(dut, pads, uart)
    elif FW_TEST == "spi_m":
        await drive_spi_m(dut, pads, uart)
    elif FW_TEST == "reset_inflight":
        await drive_reset_inflight(dut, pads, uart)
    elif FW_TEST == "rom_oob":
        await drive_rom_oob(dut, uart)
    elif FW_TEST == "bus_fault":
        await drive_bus_fault(dut, uart)
    elif FW_TEST == "gpio_sync":
        await drive_gpio_sync(dut, pads, uart)
    elif FW_TEST == "irq_sources":
        await drive_irq_sources(dut, pads, uart)
    elif FW_TEST == "spi_s_loop":
        cocotb.start_soon(loop_spi(dut, pads))
        await expect_test_result(uart, "spi_s_loop")
    else:
        await expect_test_result(uart, FW_TEST or "firmware", timeout_ms=timeout_ms)


# --------------------------------------------------------------------------
# Driven firmware, booted straight from the ROM
# --------------------------------------------------------------------------
#
# The fw_rom/debug/trace targets. Under default/boot the same drivers are
# reached through score_firmware() instead, so these skip when the ROM holds
# the bootloader - otherwise they would sit waiting for an application that
# has not been loaded yet.

@soc_test(skip=FW_TEST != "uart_echo" or ROM_IS_BOOTLOADER)
async def test_uart_echo(dut):
    """sw/tests/test_uart_echo.c, running from the ROM."""
    _, uart = await bring_up(dut)
    await drive_uart_echo(dut, uart)


@soc_test(skip=FW_TEST != "gpio_echo" or ROM_IS_BOOTLOADER)
async def test_gpio_patterns(dut):
    """sw/tests/test_gpio_echo.c, running from the ROM."""
    pads, uart = await bring_up(dut)
    await drive_gpio_patterns(dut, pads, uart)


@soc_test(skip=FW_TEST != "qspi" or ROM_IS_BOOTLOADER)
async def test_qspi(dut):
    """sw/tests/test_qspi.c, running from the ROM."""
    _, uart = await bring_up(dut)
    await drive_qspi(dut, uart)


@soc_test(skip=FW_TEST != "spi_m" or ROM_IS_BOOTLOADER)
async def test_spi_m(dut):
    """sw/tests/test_spi_m.c against an APS6404L model, running from the ROM."""
    pads, uart = await bring_up(dut)
    await drive_spi_m(dut, pads, uart)
