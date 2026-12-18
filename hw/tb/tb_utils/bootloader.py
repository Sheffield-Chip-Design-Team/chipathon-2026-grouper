"""Wire protocol for the GrouperSoC ROM bootloader.

The bootloader (sw/boot/bootloader.c) runs from ROM out of reset, accepts
commands on the UART, and can swap the memory banks to hand over to an image it
has just received. This module is the host half of that conversation.

It is deliberately pure - it builds and parses bytes and does no I/O, and
imports neither cocotb nor pyserial - so the same code serves both ends:

    hw/tb/top/test_soc.py   drives the simulated UART pins
    sw/scripts/load_fw.py   drives a real serial port

Protocol, as implemented by main() in sw/boot/bootloader.c:

    '\\n'                            echoed back, a liveness check
    'R' <addr:4> <len:4>            read len WORDS from addr, each echoed back
    'W' <addr:4> <len:4> <word:4>.. write len WORDS to addr
    'B'                             swap the banks and reboot into RAM

Two things about it are easy to get wrong:

  * len is a count of 32-bit words, not of bytes.
  * every 32-bit value on the wire is big-endian - rx_uint()/tx_uint() shift
    from the top of the word - while an image file is a little-endian byte
    stream. word_bytes()/image_words() are the only places that conversion
    happens.

There is no acknowledgement for a write, so a byte dropped anywhere in a 'W'
silently shifts everything after it. read_words() against what was just written
is the only way to know it arrived; both callers default that check on.
"""

import struct

# Commands. Single bytes, matching the switch in bootloader.c's main().
CMD_PING = b"\n"
CMD_READ = b"R"
CMD_WRITE = b"W"
CMD_BOOT = b"B"

# The greeting the bootloader prints once it is ready for commands.
GREETING = "hi"

# Where RAM answers while the bootloader is running, i.e. with bank_switch
# still 0. Matches RAM_BASE in sw/src/config.h and the decode on
# mem_la_addr[31:29] in hw/rtl/cpu_ss.sv. After 'B' the same memory appears at
# zero, which is what sw/boot/ram.ld links for - so an image is *written* here
# and *runs* at 0.
RAM_BASE = 0x4000_0000

# cpu_ss's RAM_ADDR_WIDTH=11 (see hw/rtl/digital_ss.sv), 2048 words.
RAM_SIZE = 8 * 1024

# The top of RAM is not available to an image. main() in sw/boot/bootloader.c
# is __attribute__((naked)): it emits no prologue, so it spills its locals to
# fixed offsets at the sp it starts with, and sw/boot/boot.ld biases _estack
# down by _boot_frame_bytes so those stores land in real RAM rather than
# wrapping onto word 0. Those bytes are live for as long as the bootloader is
# running, which includes every 'W' - an image reaching them would be
# overwritten by the very command loading it.
#
# Keep this in step with _boot_frame_bytes in sw/boot/boot.ld.
BOOT_STACK_BYTES = 16

# What an image may actually occupy.
RAM_USABLE = RAM_SIZE - BOOT_STACK_BYTES

WORD_BYTES = 4


class BootloaderError(Exception):
    """Malformed response, or a request that cannot be sent as it stands."""


def word_bytes(value):
    """One 32-bit value as the bootloader expects it: big-endian."""
    return struct.pack(">I", value & 0xFFFF_FFFF)


def image_words(image):
    """A firmware image as a list of 32-bit words.

    `image` is a path or raw bytes. The file is the little-endian byte stream
    objcopy produced (sw/build/firmware.bin), so this is the little-endian
    decode; the big-endian re-encoding for the wire happens in frame_write.

    A trailing partial word is zero-padded. That only affects bytes past the
    end of the image, which nothing reads.
    """
    if isinstance(image, (bytes, bytearray)):
        data = bytes(image)
    else:
        with open(image, "rb") as handle:
            data = handle.read()

    if not data:
        raise BootloaderError(f"{image!r} is empty - nothing to load")

    pad = (-len(data)) % WORD_BYTES
    data += b"\x00" * pad
    return list(struct.unpack(f"<{len(data) // WORD_BYTES}I", data))


def check_image(words, addr=RAM_BASE, ram_base=RAM_BASE, ram_size=RAM_USABLE):
    """Reject an image that would not fit before any of it is sent.

    The bootloader does no bounds checking: a 'W' past the end of RAM just
    writes to the aliases of it, quietly corrupting the start of the image.

    `ram_size` defaults to RAM_USABLE, not RAM_SIZE: the top BOOT_STACK_BYTES
    are the naked bootloader's spill slots and are clobbered while the load is
    still in progress.
    """
    size = len(words) * WORD_BYTES
    end = ram_base + ram_size

    if addr < ram_base or addr >= end:
        raise BootloaderError(
            f"load address {addr:#010x} is outside RAM "
            f"({ram_base:#010x}-{end - 1:#010x})"
        )
    if addr + size > end:
        raise BootloaderError(
            f"image is {size} bytes at {addr:#010x}, which overruns the "
            f"usable window by {addr + size - end} bytes. RAM is {RAM_SIZE} "
            f"bytes (cpu_ss RAM_ADDR_WIDTH=11), of which the top "
            f"{RAM_SIZE - ram_size} are the bootloader's spill slots, leaving "
            f"{ram_size} to hold code, data, bss and the stack - check the "
            f"ram.ld link"
        )
    if addr % WORD_BYTES:
        raise BootloaderError(f"load address {addr:#010x} is not word aligned")


def frame_ping():
    """Liveness check. The bootloader echoes a newline back."""
    return CMD_PING


def frame_write(addr, words):
    """'W' - write `words` to `addr`."""
    out = bytearray(CMD_WRITE)
    out += word_bytes(addr)
    out += word_bytes(len(words))
    for word in words:
        out += word_bytes(word)
    return bytes(out)


def frame_read(addr, count):
    """'R' - request `count` words from `addr`. Response is 4*count bytes."""
    out = bytearray(CMD_READ)
    out += word_bytes(addr)
    out += word_bytes(count)
    return bytes(out)


def frame_boot():
    """'B' - swap the banks and reboot into RAM. Nothing is sent back."""
    return CMD_BOOT


def read_response_len(count):
    """How many bytes a `frame_read(_, count)` will produce."""
    return count * WORD_BYTES


def parse_words(data, count):
    """Decode a read response into words."""
    expected = read_response_len(count)
    if len(data) != expected:
        raise BootloaderError(
            f"expected {expected} bytes for {count} words, got {len(data)}. "
            f"A short read usually means the link dropped a byte and the "
            f"bootloader is still waiting for the rest of a command"
        )
    return list(struct.unpack(f">{count}I", data))


def compare_words(sent, got, addr=RAM_BASE):
    """First mismatch between what was written and what read back, or None.

    Returns a ready-made message rather than raising, so a caller can decide
    whether a mismatch is fatal (it usually is) and log it in its own style.
    """
    if len(sent) != len(got):
        return f"read back {len(got)} words, wrote {len(sent)}"

    for index, (want, have) in enumerate(zip(sent, got)):
        if want != have:
            return (
                f"mismatch at {addr + index * WORD_BYTES:#010x} "
                f"(word {index}): wrote {want:#010x}, read {have:#010x}"
            )
    return None


def chunks(words, size):
    """Split `words` into runs of at most `size`, for progress and verify."""
    for start in range(0, len(words), size):
        yield start, words[start:start + size]


# --------------------------------------------------------------------------
# Reporting
# --------------------------------------------------------------------------
#
# A read response is machine code. Decoded as text it is line noise - and
# worse, it contains 0x0a bytes, so anything assembling lines will chop it into
# nonsense at arbitrary points. Everything that reports memory contents should
# go through the formatters here.

# Hex characters per output line. 256 is 128 bytes, or 32 words. The group
# separators below are on top of this - it counts hex digits, not columns.
HEX_PER_LINE = 256


def format_words(words, addr=RAM_BASE, hex_per_line=HEX_PER_LINE):
    """Render words as address-prefixed hex lines.

    Words are printed as values, most significant digit first, which is how a
    disassembler shows them - so a line here can be compared directly against
    sw/build/firmware.dis. That is deliberately *not* the byte order they
    travel in; use format_bytes for a raw wire capture.
    """
    per_line = max(1, hex_per_line // (WORD_BYTES * 2))

    lines = []
    for start in range(0, len(words), per_line):
        row = words[start:start + per_line]
        body = " ".join(f"{word:08x}" for word in row)
        lines.append(f"{addr + start * WORD_BYTES:08x}  {body}")
    return "\n".join(lines)


def format_bytes(data, addr=RAM_BASE, hex_per_line=HEX_PER_LINE, group=WORD_BYTES):
    """Render raw bytes as address-prefixed hex lines, in the order received."""
    per_line = max(1, hex_per_line // 2)

    lines = []
    for start in range(0, len(data), per_line):
        row = data[start:start + per_line]
        if group:
            body = " ".join(
                row[i:i + group].hex() for i in range(0, len(row), group)
            )
        else:
            body = row.hex()
        lines.append(f"{addr + start:08x}  {body}")
    return "\n".join(lines)


def format_diff(sent, got, addr=RAM_BASE, context=4):
    """Expected against actual, around the first word that differs.

    Dumping several hundred words on a mismatch buries the one that matters,
    so this shows a window: whichever line the first bad word falls on, plus
    `context` words either side.
    """
    limit = min(len(sent), len(got))
    first = next((i for i in range(limit) if sent[i] != got[i]), limit)

    start = max(0, first - context)
    end = min(max(len(sent), len(got)), first + context + 1)

    window_addr = addr + start * WORD_BYTES
    return (
        f"first difference at word {first} ({addr + first * WORD_BYTES:#010x})\n"
        f"  wrote  {format_words(sent[start:end], window_addr)}\n"
        f"  read   {format_words(got[start:end], window_addr)}"
    )


# --------------------------------------------------------------------------
# Booting an image from the PSRAM
# --------------------------------------------------------------------------
#
# The boot ROM knows nothing about the QSPI, and the PSRAM is volatile, so an
# image linked for the PSRAM (build_fw.sh --link psram, sw/boot/psram.ld) is
# booted with the bootloader's own commands, no ROM change:
#
#   1. psram_bringup(): 'W' writes that route pads 8-14 to the QSPI, bypass
#      the SIO input synchronisers, send Enter Quad Mode (0x35) to the PSRAM in
#      single-bit mode and switch the controller to QPI at CLKDIV 0;
#   2. a 'R' of QSPI STATUS, checked by psram_status_ok();
#   3. the image written into the window at QSPI_MEM_BASE;
#   4. jump_stub() written at RAM word 0 (RAM_BASE before the bank switch);
#   5. 'B'. The CPU restarts in RAM at 0, takes the jump and fetches reset_vec
#      from the window. The bank switch resets only the CPU, so the GPIO and
#      QSPI set-up survive it.
#
# The steps need no waiting on the host side: the 0x35 takes 16 SCK (1.6 us at
# CLKDIV 0) and the next command is at least 13 bytes behind it on the UART.

GPIO_BASE = 0x8000_4000
GPIO_ALTSEL = GPIO_BASE + 0x0C
GPIO_SYNC_EN_N = GPIO_BASE + 0x14
GPIO_IE = GPIO_BASE + 0x18

QSPI_BASE = 0x8000_5000
QSPI_CTRL = QSPI_BASE + 0x00
QSPI_CMD = QSPI_BASE + 0x04
QSPI_STATUS = QSPI_BASE + 0x08

QSPI_MEM_BASE = 0x8002_0000
QSPI_MEM_SIZE = 8 * 1024 * 1024

QSPI_PIN_SCK, QSPI_PIN_CE_N0, QSPI_PIN_CE_N1 = 8, 9, 10
QSPI_PIN_SIO = (11, 12, 13, 14)
QSPI_SIO_MASK = sum(1 << pin for pin in QSPI_PIN_SIO)
# CE#1 as well: the QSPI holds it high, so a NOR on the board stays deselected
# instead of floating while the PSRAM is in use.
QSPI_PSRAM_PADS = (1 << QSPI_PIN_SCK) | (1 << QSPI_PIN_CE_N0) | (1 << QSPI_PIN_CE_N1) | QSPI_SIO_MASK

QSPI_CTRL_QUAD = 1 << 2
QSPI_CMD_START = 1 << 0
QSPI_STATUS_BUSY = 1 << 0
QSPI_STATUS_INIT_DONE = 1 << 1
QSPI_STATUS_ERRORS = 0b111 << 4         # CFG_ERR, WRITE_BLOCKED, ADDR_ERR
PSRAM_ENTER_QUAD = 0x35
PSRAM_EXIT_QUAD = 0xF5

# RAM bytes sw/boot/psram.ld leaves for the jump stub (RAM ORIGIN 0x10).
RAM_STUB_BYTES = 16


def psram_bringup():
    """The 'W' writes that put the QSPI and the PSRAM into QPI mode, as
    (address, [words]) pairs in order.

    Exit Quad Mode is sent in QPI first: a reset that does not power the
    PSRAM down leaves it in QPI, where the single-bit 0x35 would arrive as a
    4-bit command. A PSRAM already in SPI mode sees two SCK of the 0xF5 and
    ignores it. Each 'W' takes far longer over the UART than either command,
    so neither CTRL write lands while the engine is busy."""
    return [
        (GPIO_ALTSEL, [QSPI_PSRAM_PADS]),
        (GPIO_IE, [QSPI_SIO_MASK]),
        (GPIO_SYNC_EN_N, [QSPI_SIO_MASK]),
        (QSPI_CTRL, [QSPI_CTRL_QUAD]),                          # QPI, CLKDIV 0, mode 0
        (QSPI_CMD, [(PSRAM_EXIT_QUAD << 16) | QSPI_CMD_START]),   # bare 0xF5 to the PSRAM
        (QSPI_CTRL, [0]),                                       # single-bit, CLKDIV 0, mode 0
        (QSPI_CMD, [(PSRAM_ENTER_QUAD << 16) | QSPI_CMD_START]),  # bare 0x35 to the PSRAM
        (QSPI_CTRL, [QSPI_CTRL_QUAD]),                          # QPI from here on
    ]


def psram_status_ok(status):
    """None if QSPI STATUS after psram_bringup() is as expected, else why not."""
    if status & QSPI_STATUS_BUSY:
        return f"QSPI still busy (STATUS {status:#x})"
    if not status & QSPI_STATUS_INIT_DONE:
        return f"PSRAM did not take Enter Quad Mode (STATUS {status:#x}, INIT_DONE clear)"
    if status & QSPI_STATUS_ERRORS:
        return f"QSPI reported an error (STATUS {status:#x})"
    return None


def jump_stub(entry=QSPI_MEM_BASE):
    """RAM words that jump to `entry`: lui t0, entry[31:12]; jr t0."""
    if entry & 0xFFF:
        raise BootloaderError(f"entry {entry:#x} is not 4 KiB aligned")
    lui_t0 = (entry & 0xFFFF_F000) | (5 << 7) | 0x37
    jr_t0 = (5 << 15) | 0x67
    return [lui_t0, jr_t0]


def check_psram_image(words):
    """Reject an image that does not fit the 8 MiB window."""
    if len(words) * WORD_BYTES > QSPI_MEM_SIZE:
        raise BootloaderError(
            f"image is {len(words) * WORD_BYTES} bytes; the PSRAM window holds {QSPI_MEM_SIZE}")
