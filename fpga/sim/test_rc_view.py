#!/usr/bin/env python3
"""The PC side of the raycaster against a fake board: no hardware, no window.

  python fpga/sim/test_rc_view.py

FakeBoard speaks the boot ROM, flash_writer.c and raycaster.c protocols.
"""
import random
import subprocess
import sys
import zlib
from pathlib import Path

FPGA = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FPGA / "sw"))
import rc_proto  # noqa: E402
import rc_view  # noqa: E402

PACK = (rc_view.DEMO / "raycaster_assets.bin").read_bytes()


class FakeBoard:
    """A pyserial look-alike."""

    def __init__(self, flash=b"", psram=True, max_baud=10**7, corrupt_page=None):
        self.flash, self.psram, self.max_baud, self.corrupt_page = bytearray(flash), psram, max_baud, corrupt_page
        self.mode, self.ram, self.inp, self.out = "rom", {}, bytearray(), bytearray()
        self.baudrate, self.board_baud, self.streaming = 115200, 115200, False

    in_waiting = property(lambda s: len(s.out))
    def flush(self): pass
    def reset_input_buffer(self): self.out.clear()

    def read(self, n=1):
        if self.mode == "raycaster" and not self.out and not self.streaming:
            self.board_baud = 115200
            self.say(b"RC1 clk=02625a00 psram=%d crc=00000000\n" % self.psram)
        data = bytes(self.out[:n])
        del self.out[:n]
        return data

    def say(self, data):
        good = self.baudrate == self.board_baud and self.baudrate <= self.max_baud
        self.out += data if good else bytes(random.randrange(256) for _ in data)

    def write(self, data):
        self.inp += data
        while self.inp and self.step():
            pass

    def take(self, n):
        d = bytes(self.inp[:n])
        del self.inp[:n]
        return d

    def step(self):
        c, b = self.inp[:1], self.inp
        if self.mode == "rom":
            if c == b"\n":
                self.say(b"\n")
            elif c in (b"W", b"R"):
                if len(b) < 9: return False
                addr, n = int.from_bytes(b[1:5], "big"), int.from_bytes(b[5:9], "big")
                if c == b"W":
                    if len(b) < 9 + 4 * n: return False
                    for i in range(n): self.ram[addr + 4 * i] = bytes(b[9 + 4 * i:13 + 4 * i])
                    self.take(9 + 4 * n)
                else:
                    self.take(9)
                    self.say(b"".join(self.ram.get(addr + 4 * i, bytes(4)) for i in range(n)))
                return True
            elif c == b"B":
                image = b"".join(self.ram[a][::-1] for a in sorted(self.ram))
                name = "raycaster" if b"RC1 " in image else "flash_writer"
                self.mode, self.ram = name, {}
                if name == "flash_writer":
                    self.say(b"FW1 id=1840ef pack=%d crc=%08x\n" % (self.good(), int.from_bytes(self.flash[12:16], "little")))
        elif self.mode == "flash_writer":
            if c == b"E":
                if len(b) < 2: return False
                self.flash = bytearray(b"\xff" * (b[1] << 16))
                self.say(b"." * b[1] + b"K")
                self.take(1)
            elif c == b"P":
                if len(b) < 260: return False
                f = self.take(260)
                n, x = f[1] << 8 | f[2], 0
                for v in f[3:]: x ^= v
                if n == self.corrupt_page: x, self.corrupt_page = 1, None
                if not x: self.flash[256 * n:256 * n + 256] = f[3:259]
                self.say(b"?" if x else b"K")
                return True
            elif c == b"V": self.say(b"K" if self.good() else b"!")
            elif c == b"X": self.say(b"K" if self.psram else b"!")
            elif c == b"Z": self.mode = "rom"; self.say(b"hi\n")
        elif c == b"G":
            if len(b) < 2: return False
            self.board_baud = 40_000_000 // (8 * (b[1] + 1))
            self.take(2)
            # The PC changes its own rate after this; deliver on its next flush
            board, div_baud = self, self.board_baud
            orig = self.reset_input_buffer
            def later():
                orig(); del board.reset_input_buffer
                board.say(rc_proto.LINK_TEST)
            self.reset_input_buffer = later
            return True
        elif c == b"K": self.streaming = True
        self.take(1)
        return True

    def good(self):
        n = int.from_bytes(self.flash[8:12], "little")
        return self.flash[:4] == b"SHRC" and zlib.crc32(self.flash[256:256 + n]) == int.from_bytes(self.flash[12:16], "little")


def packet(row, data):
    body = bytes([row, len(data)]) + data
    return b"\xa5" + body + rc_proto.checksum(body)


def frame(pic, n):
    out = b""
    for y in range(120):
        r = pic[160 * y:160 * y + 160]
        out += packet(y, b"\x7f" + r[:128] + b"\x1f" + r[128:])
    return out + packet(240, bytes([n, 0, 0, 0, 0, 0, 3]))


def check(what, ok):
    print(("ok    " if ok else "FAIL  ") + what)
    return ok


def main():
    random.seed(1)
    rc_view.time.sleep = lambda s: None
    res = []
    for what, board, flashed in [
            ("empty flash is written, one page resent", FakeBoard(corrupt_page=100), True),
            ("textures already there are left alone", FakeBoard(flash=PACK), False),
            ("no PSRAM still starts", FakeBoard(flash=PACK, psram=False), False),
            ("falls back to a slower link", FakeBoard(flash=PACK, max_baud=1_200_000), False)]:
        before = bytes(board.flash)
        rc_view.prepare(board, PACK)
        rc_view.start_demo(board)
        res.append(check(what, board.streaming and board.good() and (bytes(board.flash) != before) == flashed
                         and board.baudrate <= board.max_baud))

    pics = [bytes(random.choices(range(256), k=19200)) for _ in range(6)]
    data = bytearray(b"".join(frame(p, i) for i, p in enumerate(pics)))
    s = rc_proto.Stream()
    infos = [i for k in range(0, len(data), 777) for i in s.feed(data[k:k + 777])]
    res.append(check("clean stream", len(infos) == 6 and s.bad == 0 and s.picture() == pics[-1]))
    size = len(data) // 6
    for _ in range(40):                                     # drop or flip bytes, not in the last frame
        k = random.randrange(5 * size - 200)
        if random.random() < 0.5: del data[k]
        else: data[k] ^= 1 << random.randrange(8)
    s = rc_proto.Stream()
    s.feed(data)
    res.append(check("recovers after lost and corrupt bytes", s.bad > 0 and s.picture() == pics[-1]))
    # The command as typed: it must get as far as opening the port
    r = subprocess.run([sys.executable, FPGA / "fpga.py", "raycast", "--port", "no-such-port"],
                       capture_output=True, text=True, cwd=FPGA.parent)
    res.append(check("fpga.py raycast starts", "no-such-port" in r.stderr and "Traceback" not in r.stderr))
    sys.exit(0 if all(res) else 1)


if __name__ == "__main__":
    main()
