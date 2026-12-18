"""The raycaster's picture stream (see fpga/sw/raycaster.c): packet framing and
row decoding. No I/O, so the PC viewer and the simulation test share it."""

W, H = 160, 120
SYNC = 0xA5
END_ROW = 240
LINK_TEST = bytes(range(64))
MAX_PAYLOAD = W + 4


def checksum(body):
    s1 = s2 = 0
    for b in body:
        s1 = (s1 + b) & 255
        s2 = (s2 + s1) & 255
    return bytes((s1, s2))


def decode_row(old, data):
    """New row from the old one and the packet's tokens; None if malformed."""
    row, x, i = bytearray(old), 0, 0
    while i < len(data):
        t = data[i]
        i += 1
        n = t + 1 if t < 0x80 else (t & 63) + 1
        if x + n > W:
            return None
        if t < 0x80:                                # literal pixels
            if i + n > len(data):
                return None
            row[x:x + n] = data[i:i + n]
            i += n
        elif t >= 0xC0:                             # a run of one colour
            if i >= len(data):
                return None
            row[x:x + n] = bytes([data[i]]) * n
            i += 1
        x += n                                      # 80-bf: unchanged
    return row if x == W else None


class Stream:
    """Feed it bytes; it keeps the picture. Lost or corrupt bytes cost only the
    rows they hit: it looks for the next packet whose checksum is right."""

    def __init__(self):
        self.buf = bytearray()
        self.rows = [bytearray(W) for _ in range(H)]
        self.bad = 0                                # bytes skipped looking for a packet
        self.info = None

    def feed(self, data):
        """Returns one info dict per completed frame."""
        self.buf += data
        done, i, b = [], 0, self.buf
        while len(b) - i >= 3:
            n = b[i + 2]
            if b[i] != SYNC or n > MAX_PAYLOAD or (b[i + 1] >= H and b[i + 1] != END_ROW):
                i += 1
                self.bad += 1
                continue
            if len(b) - i < n + 5:
                break
            if checksum(b[i + 1:i + 3 + n]) != b[i + 3 + n:i + 5 + n]:
                i += 1
                self.bad += 1
                continue
            row, p = b[i + 1], bytes(b[i + 3:i + 3 + n])
            i += n + 5
            if row == END_ROW and n == 7:
                self.info = dict(frame=p[0] | p[1] << 8, cycles=int.from_bytes(p[2:6], "little"),
                                 psram=bool(p[6] & 1), psram_ok=bool(p[6] & 2), paused=bool(p[6] & 4))
                done.append(self.info)
            elif row < H:
                new = decode_row(self.rows[row], p)
                if new:
                    self.rows[row] = new
        del b[:i]
        return done

    def picture(self):
        return b"".join(self.rows)
