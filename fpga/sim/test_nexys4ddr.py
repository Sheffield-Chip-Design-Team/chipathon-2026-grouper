"""cocotb test of the Nexys 4 DDR board top (fpga/grouper_nexys4ddr.core, target sim).

The SoC runs the real 40 MHz boot ROM (fpga/boot) and is sent the demo image
(fpga/demo/fpga_demo.bin) over the UART exactly as sw/scripts/load_fw.py does.
The raycaster tests preload RAM instead and compare its picture with the native
build of the same drawing code (fpga/sim/rc_native.c).
Board parts are modelled here: the PC's UART, an ADXL362 that answers its ID
and axis registers, and a PDM microphone. Xilinx primitives come from
fpga/sim/xilinx_stubs.v.

Run (repo root on PYTHONPATH):
    fusesoc run --no-export --target=sim sharc:fpga:grouper_nexys4ddr
"""

import subprocess
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer, with_timeout

from fpga.sw import fpga_mem, rc_proto
from hw.tb.tb_utils import bootloader

REPO = Path(__file__).resolve().parents[2]
IMAGE = REPO / "fpga" / "demo" / "fpga_demo.bin"
BIT_NS = 344 * 25                     # 116279 baud at 40 MHz
OLD_WIRING = 1 << 13                  # SW13 up: display, RGB LEDs and mic instead of the Pmod


class Uart:
    """The PC end of the USB-UART."""

    def __init__(self, dut):
        self.dut = dut
        self.text = ""
        self.raw = bytearray()
        self.bit = BIT_NS
        dut.UART_TXD_IN.value = 1
        cocotb.start_soon(self._rx())

    async def _rx(self):
        line = self.dut.UART_RXD_OUT
        while True:
            await FallingEdge(line)
            bit = self.bit
            await Timer(bit // 2, "ns")
            if int(line.value):
                continue
            v = 0
            for i in range(8):
                await Timer(bit, "ns")
                v |= int(line.value) << i
            await Timer(bit, "ns")
            self.raw.append(v)
            ch = chr(v)
            self.text += ch
            if ch == "\n":
                self.dut._log.info("uart: %s", self.text.rsplit("\n", 2)[-2])

    async def send(self, data):
        for b in data:
            self.dut.UART_TXD_IN.value = 0
            await Timer(self.bit, "ns")
            for i in range(8):
                self.dut.UART_TXD_IN.value = (b >> i) & 1
                await Timer(self.bit, "ns")
            self.dut.UART_TXD_IN.value = 1
            await Timer(self.bit, "ns")

    async def expect(self, s, timeout_ms=50):
        async def wait():
            while s not in self.text:
                await Timer(20, "us")
        await with_timeout(wait(), timeout_ms, "ms")
        idx = self.text.index(s) + len(s)
        seen, self.text = self.text[:idx], self.text[idx:]
        return seen


async def adxl362(dut, log):
    """ADXL362 model: 0x0B reg -> read from reg on, 0x0A reg val -> write."""
    regs = {0x00: 0xAD, 0x01: 0x1D, 0x02: 0xF2, 0x0E: 0x2C, 0x0F: 0x01, 0x10: 0xF6, 0x11: 0xFF, 0x12: 0xE8, 0x13: 0x03}
    while True:
        await FallingEdge(dut.ACL_CSN)
        byte_i, bits, cur, out, addr, cmd = 0, 0, 0, 0, 0, 0
        dut.ACL_MISO.value = 0
        while int(dut.ACL_CSN.value) == 0:
            await cocotb.triggers.First(RisingEdge(dut.ACL_SCLK), RisingEdge(dut.ACL_CSN))
            if int(dut.ACL_CSN.value):
                break
            cur = (cur << 1) | int(dut.ACL_MOSI.value)
            bits += 1
            await FallingEdge(dut.ACL_SCLK)
            if bits < 8:
                dut.ACL_MISO.value = (out >> (7 - bits)) & 1
                continue
            if byte_i == 0:
                cmd = cur
            elif byte_i == 1:
                addr = cur
            elif cmd == 0x0A:
                regs[addr] = cur
                log.info("adxl362: write reg 0x%02x = 0x%02x", addr, cur)
                addr += 1
            byte_i, bits, cur = byte_i + 1, 0, 0
            if cmd == 0x0B and byte_i >= 2:
                out = regs.get(addr, 0)
                addr += 1
            dut.ACL_MISO.value = (out >> 7) & 1
        dut.ACL_MISO.value = 0


async def pdm_mic(dut):
    """PDM microphone: a fixed 75 %-ones pattern, clocked by M_CLK."""
    pattern, n = 0b1101_1011_0111_1110, 0
    while True:
        await RisingEdge(dut.M_CLK)
        await Timer(30, "ns")
        dut.M_DATA.value = (pattern >> (n % 16)) & 1
        n += 1


async def boot(dut, sw=0):
    cocotb.start_soon(Clock(dut.CLK100MHZ, 10, "ns").start())
    dut.SW.value = sw
    dut.BTNU.value = dut.BTNL.value = dut.BTNR.value = dut.BTND.value = 0
    dut.ACL_MISO.value = 0
    dut.M_DATA.value = 0
    dut.CPU_RESETN.value = 0
    uart = Uart(dut)
    await ClockCycles(dut.CLK100MHZ, 50)
    dut.CPU_RESETN.value = 1
    await uart.expect("hi\n", timeout_ms=2)
    return uart


@cocotb.test()
async def test_demo(dut):
    """Boot ROM -> load the demo over UART -> exercise the menu."""
    uart = await boot(dut, sw=OLD_WIRING)
    cocotb.start_soon(adxl362(dut, dut._log))
    cocotb.start_soon(pdm_mic(dut))

    words = bootloader.image_words(IMAGE.read_bytes())
    for i in range(0, len(words), 64):
        await uart.send(bootloader.frame_write(bootloader.RAM_BASE + 4 * i, words[i:i + 64]))
    dut._log.info("sent %d words", len(words))
    await uart.send(bootloader.frame_read(bootloader.RAM_BASE, 4))
    await Timer(20 * BIT_NS, "ns")
    await uart.send(bootloader.frame_boot())

    await uart.expect("RV32", timeout_ms=40)
    await uart.expect("[u]art-irq", timeout_ms=40)
    digits = [int(dut.u_board.u_disp.digit[i].value) for i in range(8)]
    assert digits[7] == 0x3D, f"display should start with 'G', got {digits}"

    await uart.send(b"b")
    bench = await uart.expect("[u]art-irq", timeout_ms=400)
    assert "primes < 4096" in bench and "-> 564" in bench, bench

    await uart.send(b"a")
    acc = await uart.expect("mg", timeout_ms=200)
    assert "ID ad 1d f2 (ADXL362)" in acc, acc
    assert "x   300  y   -10  z  1000 mg" in acc, acc
    await uart.send(b"q")
    await uart.expect("[u]art-irq", timeout_ms=100)

    await uart.send(b"m")
    await uart.expect("  level", timeout_ms=100)         # a reading, not the "Microphone level" title
    mic = await uart.expect("\n", timeout_ms=5)
    ones = int(mic.split("ones ")[1].split("/")[0])
    assert 94 <= ones <= 97, mic                         # 75 % of 128 per 16 bytes
    assert int(dut.ACL_CSN.value) == 1
    await uart.send(b"q")
    await uart.expect("[u]art-irq", timeout_ms=100)

    await uart.send(b"u")
    await uart.expect("ESC to stop\n", timeout_ms=20)
    await uart.send(b"x")
    echo = await uart.expect("\n", timeout_ms=20)
    assert "'x' 0x78" in echo, echo
    await uart.send(bytes([27]))
    await uart.expect("[u]art-irq", timeout_ms=20)

    await uart.send(b"l")
    await uart.expect("any key", timeout_ms=20)
    seen = set()
    for _ in range(4000):
        await ClockCycles(dut.CLK100MHZ, 50)
        seen.add(int(dut.LED16_R.value))
    assert seen == {0, 1}, "RGB LED16 red should be PWM'd"
    await uart.send(b"q")
    await uart.expect("[u]art-irq", timeout_ms=100)


@cocotb.test()
async def test_autoboot(dut):
    """SW15 up: the wrapper answers the boot ROM's 'hi' with 'B'.

    The wrapper sends 'B' as soon as it sees the 'i', while the ROM's '\n' is
    still on the wire, so watch its TX from before reset.
    """
    sent = []

    async def watch():
        tx = dut.u_board.u_autoboot.tx
        while True:
            await FallingEdge(tx)
            await Timer(BIT_NS // 2, "ns")
            v = 0
            for i in range(8):
                await Timer(BIT_NS, "ns")
                v |= int(tx.value) << i
            sent.append(v)

    cocotb.start_soon(watch())
    await boot(dut, sw=1 << 15)
    await Timer(2 * 10 * BIT_NS, "ns")
    assert sent == [ord("B")], sent


# ---------------------------------------------------------------- raycaster

DEMO = REPO / "fpga" / "demo"
PACK = Path(__file__).with_name("build") / "small_pack.bin"      # make_assets.py --small
NATIVE = Path(__file__).with_name("build") / "rc_native"
SCENE0 = (0, 8 * 4096, 8 * 4096, 300, 0, 0, 14000)               # as in raycaster.c


def native(*scenes, flash=False):
    """The same frames from the native build: 160 x 120 palette indices each."""
    out = PACK.with_name("native.raw")
    env = {"RC_FLASH": "1"} if flash else {}
    subprocess.run([NATIVE, PACK, out, *(str(v) for s in scenes for v in s)], check=True, env=env)
    data = out.read_bytes()
    return [data[i:i + 19200] for i in range(0, len(data), 19200)]


def ram_byte(dut, a):
    k = (a >> 12) * 4 + (a & 3)
    ram = dut.u_board.u_soc.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram
    return int(ram.gen_sram[k].u_wrapper.u_sram_macro.u_ramb18.mem[(a >> 2) & 1023].value)


def stack_used(dut):
    """Bytes of stack touched. preload() zeroes RAM, so this is the top run down
    to the last 64 bytes of zeros above the image's data."""
    a, zeros = 8188, 0
    while zeros < 64 and a > 0:
        zeros = zeros + 4 if not any(ram_byte(dut, a + i) for i in range(4)) else 0
        a -= 4
    return 8192 - (a + 4 + zeros)


def preload(dut, name):
    """Put an image straight into the RAM block RAMs; sending it takes 0.6 s of simulated time."""
    img = fpga_mem.load_image(DEMO / f"{name}.bin")
    ram = dut.u_board.u_soc.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram
    for k in range(fpga_mem.NUM_BRAMS):
        mem = ram.gen_sram[k].u_wrapper.u_sram_macro.u_ramb18.mem
        for e, b in enumerate(fpga_mem.lane_bytes(img, k)):
            mem[e].value = b


async def start(dut, name, flash=None, psram=True):
    uart = await boot(dut)
    dut.u_pmod.off.value = 0 if psram else 1
    if flash:
        for i, b in enumerate(flash):
            dut.u_pmod.flash[i].value = b
    preload(dut, name)
    await Timer(1, "us")
    await uart.send(bootloader.frame_boot())
    return uart


async def start_raycaster(dut, psram=True):
    """flash_writer prepares the PSRAM and goes back to the ROM; then the raycaster."""
    uart = await start(dut, "flash_writer", PACK.read_bytes(), psram)
    assert "id=1840ef pack=1" in await uart.expect("\n", timeout_ms=1500)
    await uart.send(b"X")
    await uart.expect("K" if psram else "!", timeout_ms=1500)
    uart.text = ""
    await uart.send(b"Z")
    await uart.expect("hi\n", timeout_ms=50)
    preload(dut, "raycaster")
    await uart.send(bootloader.frame_boot())
    hello = await uart.expect("\n", timeout_ms=1500)
    assert f"clk=02625a00 psram={int(psram)} crc=" in hello, hello
    return uart


async def connect(uart, div):
    """What fpga.py raycast does: change rate, check the test bytes, start."""
    uart.raw.clear()
    await uart.send(b"G" + bytes([div]))
    uart.bit = 25 * 8 * (div + 1)

    async def wait():
        while len(uart.raw) < len(rc_proto.LINK_TEST):
            await Timer(50, "us")
    await with_timeout(wait(), 100, "ms")
    assert bytes(uart.raw) == rc_proto.LINK_TEST, uart.raw.hex()
    uart.raw.clear()
    await uart.send(b"K")


async def frames(uart, count):
    stream, out, pos = rc_proto.Stream(), [], 0
    for _ in range(4000):
        await Timer(100, "us")
        n = len(uart.raw)
        for info in stream.feed(bytes(uart.raw[pos:n])):
            out.append((stream.picture(), info))
            uart.dut._log.info("frame %s", info)
        pos = n
        if len(out) >= count:
            assert stream.bad == 0
            return out[:count]
    raise AssertionError(f"only {len(out)} frames")


def same(got, want):
    bad = [i for i in range(19200) if got[i] != want[i]]
    assert not bad, f"{len(bad)} pixels differ, first at x {bad[0] % 160} y {bad[0] // 160}"


@cocotb.test()
async def test_raycast_psram(dut):
    """Textures copied to PSRAM; whole first frame and differences in the second."""
    uart = await start_raycaster(dut)
    await connect(uart, 1)
    got = await frames(uart, 2)
    # Second scene: one step of main()'s motion; cos(10) and sin(10) in Q12
    want = native(SCENE0, (5, 8 * 4096 + 2047, 8 * 4096 + 30, 306, 24, 2, 14000))
    same(got[0][0], want[0])
    assert got[0][1]["psram"]
    dut._log.info("second frame took %d cycles", got[1][1]["cycles"])
    (DEMO.parent / "sim" / "build" / "sim_frames.raw").write_bytes(got[0][0] + got[1][0])
    near = sum(a != b for a, b in zip(got[1][0], want[1]))
    assert near < 400, f"second frame: {near} pixels differ"      # camera step is off by rounding at most
    stack = stack_used(dut)
    dut._log.info("raycaster stack: %d bytes cycles", stack)
    # Back to the boot ROM without a reset
    await uart.send(b"Z")
    uart.bit = BIT_NS
    uart.text = ""
    await uart.expect("hi\n", timeout_ms=400)


@cocotb.test()
async def test_raycast_no_psram(dut):
    """No PSRAM answering: drawn from flash, at full brightness."""
    uart = await start_raycaster(dut, psram=False)
    await connect(uart, 1)
    got = await frames(uart, 1)
    same(got[0][0], native(SCENE0, flash=True)[0])
    assert not got[0][1]["psram"]


@cocotb.test()
async def test_flash_writer(dut):
    """Erase, program with a corrupted page resent, verify, back to the ROM."""
    uart = await start(dut, "flash_writer")
    assert "id=1840ef" in await uart.expect("\n", timeout_ms=50)
    uart.text = ""
    await uart.send(b"V")                                        # not erased: no pack
    await uart.expect("!", timeout_ms=50)
    await uart.send(b"E\x01")
    await uart.expect(".K", timeout_ms=50)
    # A tiny pack of its own: two body pages
    import struct
    import zlib
    body = bytes((i * 37 + 11) & 0xFF for i in range(512))
    pack = struct.pack("<4s7I", b"SHRC", 1, 512, zlib.crc32(body), 2, 0, 0, 0).ljust(256, b"\xff") + body

    async def page(n, data, spoil=0):
        x = spoil
        for b in data:
            x ^= b
        await uart.send(b"P" + bytes([n >> 8, n & 255]) + data + bytes([x]))
    await page(0, pack[:256], spoil=1)
    await uart.expect("?", timeout_ms=50)
    for n in range(3):
        await page(n, pack[256 * n:256 * n + 256])
        await uart.expect("K", timeout_ms=50)
    await uart.send(b"V")
    await uart.expect("K", timeout_ms=50)
    assert bytes(int(dut.u_pmod.flash[i].value) for i in range(768)) == pack
    await uart.send(b"Z")
    await uart.expect("hi\n", timeout_ms=50)
