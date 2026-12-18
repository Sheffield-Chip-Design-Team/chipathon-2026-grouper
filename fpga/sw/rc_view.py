"""PC side of the raycaster demo: `python fpga/fpga.py raycast --port COM5`.

Loads fpga/demo/raycaster.bin through the boot ROM, writes the texture pack to
the QSPI Pmod's flash if it is not there yet, raises the UART rate and shows the
picture in a window. Needs pyserial; the window is tkinter, which comes with
Python. Protocols: fpga/sw/raycaster.c and fpga/sw/flash_writer.c.
"""

import re
import struct
import sys
import threading
import time
from pathlib import Path

FPGA = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(FPGA / "sw"), str(FPGA.parent)]

import rc_proto  # noqa: E402
from hw.tb.tb_utils import bootloader  # noqa: E402

BAUD = 115200
DIVS = (1, 2, 4, 9)           # UART dividers to try, fastest first (2.5 Mbaud at 40 MHz)
DEMO = FPGA / "demo"
KEYS = "+-[]acpf"
HELP = "+ - spin    [ ] zoom    a tumble    c camera    p pause    f flash/PSRAM    q quit"


class DemoError(Exception):
    pass


def read_until(link, pattern, timeout):
    """Text up to and including the first match of `pattern`, else None."""
    end, seen = time.monotonic() + timeout, b""
    while time.monotonic() < end:
        seen += link.read(max(1, link.in_waiting))
        m = re.search(pattern, seen)
        if m:
            return m
    return None


def to_rom(link, wait=30):
    """Get the boot ROM listening, whatever is running now."""
    link.baudrate = BAUD
    for _ in range(2):
        link.reset_input_buffer()
        link.write(b"\n")
        if read_until(link, rb"^(hi)?\n$", 0.3):
            return
        link.write(b"Z")                             # one of our own programs: back to the ROM
        if read_until(link, rb"hi\n", 0.5):
            return
    print("Press the red CPU_RESET button on the board...", flush=True)
    link.reset_input_buffer()
    if not read_until(link, rb"hi\n", wait):
        raise DemoError("the boot ROM did not answer. Check the port, and that the FPGA is "
                        "programmed (python fpga/fpga.py program)")


def load(link, name):
    words = bootloader.image_words(DEMO / f"{name}.bin")
    bootloader.check_image(words)
    print(f"loading {name} ({4 * len(words)} bytes)", flush=True)
    for start, chunk in bootloader.chunks(words, 64):
        addr = bootloader.RAM_BASE + 4 * start
        for attempt in range(3):
            link.reset_input_buffer()
            link.write(bootloader.frame_write(addr, chunk) + bootloader.frame_read(addr, len(chunk)))
            raw = link.read(4 * len(chunk))
            if len(raw) == 4 * len(chunk) and bootloader.parse_words(raw, len(chunk)) == chunk:
                break
        else:
            raise DemoError(f"{name}: RAM did not read back correctly at {addr:#x}")
    link.write(bootloader.frame_boot())


def program(link, pack, reply):
    """Erase, write page by page, check the CRC."""
    blocks = -(-len(pack) // 65536)
    print(f"erasing {blocks} x 64 KiB", flush=True)
    link.write(b"E" + bytes([blocks]))
    while True:
        c = reply(5, "erase")
        if c == b"K":
            break
        if c != b".":
            raise DemoError("flash erase failed")
    pack = pack.ljust(-(-len(pack) // 256) * 256, b"\xff")
    pages = len(pack) // 256
    for n in range(pages):
        data, x = pack[256 * n:256 * n + 256], 0
        for b in data:
            x ^= b
        for _ in range(4):
            link.write(b"P" + bytes([n >> 8, n & 255]) + data + bytes([x]))
            c = reply(3, f"page {n}")
            if c == b"K":
                break
            if c == b"!":
                raise DemoError(f"flash page {n} did not verify")
        else:
            raise DemoError(f"page {n}: the serial link keeps corrupting data")
        if n % 16 == 15 or n == pages - 1:
            print(f"\rwriting textures {100 * (n + 1) // pages}%", end="", flush=True)
    print()
    link.write(b"V")
    if reply(5, "verify") != b"K":
        raise DemoError("the texture pack in flash has a bad CRC")


def prepare(link, pack):
    """Textures into flash if they are not there yet, then shaded copies into PSRAM."""
    want = struct.unpack_from("<I", pack, 12)[0]
    to_rom(link)
    load(link, "flash_writer")
    m = read_until(link, rb"FW1 id=(\w{6}) pack=(\d) crc=(\w{8})\n", 10)
    if not m:
        raise DemoError("the flash writer did not start")
    ident = m[1].decode()
    print(f"flash ID {ident[4:6]} {ident[2:4]} {ident[0:2]}")
    if ident in ("000000", "ffffff"):
        raise DemoError("no flash found. Is the QSPI Pmod in header JA, the right way up, and SW13 down?")

    def reply(timeout, what):
        c = link.read(1) if timeout is None else None
        end = time.monotonic() + (timeout or 0)
        while not c and time.monotonic() < end:
            c = link.read(1)
        if not c:
            raise DemoError(f"{what}: no answer")
        return c

    if m[2] == b"1" and int(m[3], 16) == want:
        print("textures already in flash")
    else:
        program(link, pack, reply)
    print("copying textures to PSRAM", flush=True)
    link.write(b"X")
    if reply(15, "PSRAM copy") != b"K":
        print("PSRAM NOT WORKING: the demo will draw straight from flash, without shading")
    link.write(b"Z")
    if not read_until(link, rb"hi\n", 2):
        to_rom(link)


def start_demo(link):
    """Load the raycaster and raise the serial rate."""
    load(link, "raycaster")
    m = read_until(link, rb"RC1 clk=(\w{8}) psram=(\d)", 10)
    if not m:
        raise DemoError("the raycaster did not start")
    clk = int(m[1], 16)
    print(f"clock {clk / 1e6:g} MHz, textures from {'PSRAM' if m[2] == b'1' else 'flash'}")

    for div in DIVS:
        rate = clk // (8 * (div + 1))
        link.baudrate = BAUD
        link.reset_input_buffer()
        if not read_until(link, rb"RC1 [^\n]*\n", 4):
            raise DemoError("lost the raycaster while setting the serial rate")
        link.write(b"G" + bytes([div]))
        link.flush()
        time.sleep(0.02)
        try:
            link.baudrate = rate
        except Exception:                            # this adapter cannot do the rate
            continue
        link.reset_input_buffer()
        if rc_proto.LINK_TEST in link.read(len(rc_proto.LINK_TEST)):
            link.write(b"K")
            print(f"serial link at {rate / 1e6:.3g} Mbaud")
            return
        print(f"serial link failed at {rate / 1e6:.3g} Mbaud, trying slower")
        link.baudrate = BAUD
        time.sleep(0.6)
    raise DemoError("no fast serial rate worked")


def show(link, pack, scale=5):
    import tkinter as tk
    pal = [pack[0x100 + 3 * i:0x103 + 3 * i] for i in range(256)]
    stream, lock, stop = rc_proto.Stream(), threading.Lock(), threading.Event()
    state = {"pic": None, "info": None, "fps": 0.0, "error": None}

    def reader():
        last = None
        try:
            while not stop.is_set():
                for info in stream.feed(link.read(max(1, min(link.in_waiting, 8192)))):
                    now = time.monotonic()
                    with lock:
                        if last:
                            state["fps"] += 0.15 * (1 / max(now - last, 1e-3) - state["fps"])
                        state["pic"], state["info"] = stream.picture(), info
                    last = now
        except Exception as exc:                     # the cable was pulled, usually
            state["error"] = str(exc)

    root = tk.Tk()
    root.title("SHaRC cube on GrouperSoC")
    root.configure(bg="#14101f")
    label = tk.Label(root, bg="#14101f")
    label.pack()
    text = tk.Label(root, bg="#14101f", fg="#e8e4f5", font=("Segoe UI", 11), justify="left", anchor="w")
    text.pack(fill="x", padx=10, pady=6)

    def tick():
        with lock:
            pic, info, fps = state["pic"], state["info"], state["fps"]
            state["pic"] = None
        if pic:
            ppm = b"P6 %d %d 255\n" % (rc_proto.W, rc_proto.H) + b"".join([pal[p] for p in pic])
            label.image = tk.PhotoImage(data=ppm, format="PPM").zoom(scale)
            label.configure(image=label.image)
        if info:
            src = "PSRAM" if info["psram"] else "flash" if info["psram_ok"] else "flash (PSRAM not working)"
            text.configure(text=f"{fps:.1f} frames/s    textures from {src}    link errors {stream.bad} bytes"
                                f"{'    paused' if info['paused'] else ''}\n{HELP}")
        if state["error"]:
            text.configure(text=f"Serial link lost: {state['error']}")
        root.after(15, tick)

    def key(event):
        if event.char == "q" or event.keysym == "Escape":
            root.destroy()
        elif event.char and event.char in KEYS + "=":
            try:
                link.write(b"+" if event.char == "=" else event.char.encode())
            except Exception as exc:
                state["error"] = str(exc)

    root.bind("<Key>", key)
    thread = threading.Thread(target=reader, daemon=True)
    thread.start()
    tick()
    root.mainloop()
    stop.set()
    thread.join(1)
    try:
        link.write(b"Z")                             # leave the board at the boot ROM
        link.flush()
        time.sleep(0.1)
    except Exception:
        pass


def main(port, scale=5, assets=None):
    import serial
    pack = Path(assets or DEMO / "raycaster_assets.bin").read_bytes()
    try:
        with serial.Serial(port, BAUD, timeout=0.5) as link:
            prepare(link, pack)
            start_demo(link)
            show(link, pack, scale)
    except serial.SerialException as exc:
        sys.exit(f"{port}: {exc}")
    except DemoError as exc:
        sys.exit(f"error: {exc}")
