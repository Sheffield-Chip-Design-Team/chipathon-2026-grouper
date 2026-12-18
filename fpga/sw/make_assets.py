#!/usr/bin/env python3
"""Build the raycaster's texture pack (fpga/demo/raycaster_assets.bin).

Needs Pillow and numpy. Only needed to change the artwork: the built pack is
committed, and fpga.py raycast writes it to the Pmod's flash.

  python fpga/sw/make_assets.py [--preview sheet.png] [--small OUT.bin]

Pack layout (little-endian), written to flash address 0:
  0x000  header, 32 bytes: magic "SHRC", version, body length, body CRC-32,
         number of shade levels, has-128-pixel-faces flag, 2 spare words
  0x100  body:
    0x0000  palette       256 x RGB (768 bytes), padded to 0x400
    0x0400  colour maps   8 x 256: palette index -> shaded palette index
    0x0C00  (spare)       padded to 0x1000
    0x1000  room          4 x 64x64: wall A, wall B (column-major), floor, ceiling
    0x5000  faces, small  6 x 64x64 (row-major)
    0xB000  faces, large  6 x 128x128 (row-major), absent in a --small pack

The SHaRC mark is fpga/assets/sharc-mark.svg, from the team's SHaRC repo.
"""

import argparse
import re
import struct
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

FPGA = Path(__file__).resolve().parents[1]
SVG = FPGA / "assets" / "sharc-mark.svg"
VERSION = 1
LEVELS = 8

BLACK, WHITE = (16, 16, 24), (245, 245, 250)
BLUE, LIGHTBLUE = (0x4B, 0x71, 0xB8), (0x6C, 0xCC, 0xD8)
ORANGE, VIOLET = (0xFE, 0xA2, 0x3A), (0x44, 0x00, 0x99)

# (background, mark) per cube face
FACES = [(BLUE, WHITE), (ORANGE, BLACK), (VIOLET, LIGHTBLUE),
         (LIGHTBLUE, VIOLET), (BLACK, ORANGE), (WHITE, BLUE)]


def svg_polygons(path):
    """Sub-paths of the mark's single potrace path (M m l c z), flattened."""
    d = re.search(r' d="([^"]*)"', path.read_text()).group(1)
    tok = re.findall(r"[Mmlcz]|-?\d+\.?\d*", d)
    polys, cur, pos, start, cmd, i = [], [], (0.0, 0.0), (0.0, 0.0), None, 0
    while i < len(tok):
        if tok[i].isalpha():
            cmd = tok[i]
            i += 1
            if cmd == "z":
                polys.append(cur)
                cur, pos = [], start
                continue
        n = {"M": 2, "m": 2, "l": 2, "c": 6}[cmd]
        v = [float(t) for t in tok[i:i + n]]
        i += n
        if cmd in "Mm":
            pos = (v[0], v[1]) if cmd == "M" else (pos[0] + v[0], pos[1] + v[1])
            start, cur = pos, [pos]
            cmd = "l"
        elif cmd == "l":
            pos = (pos[0] + v[0], pos[1] + v[1])
            cur.append(pos)
        else:
            p = [pos] + [(pos[0] + v[k], pos[1] + v[k + 1]) for k in (0, 2, 4)]
            for s in range(1, 9):
                t = s / 8
                w = ((1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t ** 3)
                cur.append(tuple(sum(a * q[k] for a, q in zip(w, p)) for k in (0, 1)))
            pos = p[3]
    return polys


def mark_mask(n, polys, size=0.74):
    """The mark as an n x n coverage mask (0..1), centred."""
    ss = 8
    big = n * ss
    pts = np.array([p for poly in polys for p in poly])
    lo, hi = pts.min(0), pts.max(0)
    scale = big * size / max(hi - lo)
    mid = (lo + hi) / 2
    acc = np.zeros((big, big), bool)
    for poly in polys:                      # even-odd fill: holes cut out
        layer = Image.new("1", (big, big))
        ImageDraw.Draw(layer).polygon(
            [(big / 2 + (x - mid[0]) * scale, big / 2 - (y - mid[1]) * scale) for x, y in poly], fill=1)
        acc ^= np.array(layer)
    return acc.reshape(n, ss, n, ss).mean((1, 3))


def blend(img, colour, mask):
    m = np.asarray(mask, float)[..., None]
    return img * (1 - m) + np.array(colour, float) * m


def circuit_board(n, colour, seed):
    """A flat colour with faint PCB traces and vias."""
    rng = np.random.default_rng(seed)
    layer = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(layer)
    u = n // 16
    for _ in range(22):
        x, y = rng.integers(1, 16, 2) * u
        dx, dy = [(1, 0), (0, 1), (-1, 0), (0, -1)][rng.integers(4)]
        a, b = rng.integers(2, 6) * u, rng.integers(1, 4) * u
        p1 = (x + dx * a, y + dy * a)
        p2 = (p1[0] + (dx + dy) * b, p1[1] + (dy + dx) * b)
        d.line([(x, y), p1, p2], fill=255, width=max(1, n // 64))
        r = max(1, n // 48)
        d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    base = np.ones((n, n, 3)) * np.array(colour, float)
    toward = (255, 255, 255) if sum(colour) < 380 else (0, 0, 0)
    return blend(base, toward, np.array(layer) / 255 * 0.22)


def bevel(img):
    n = img.shape[0]
    w = max(2, n // 24)
    out = img.copy()
    for k in range(w):
        f = 0.55 * (1 - k / w)
        out[k, k:n - k] = out[k, k:n - k] * (1 - f) + 255 * f
        out[k:n - k, k] = out[k:n - k, k] * (1 - f) + 255 * f
        out[n - 1 - k, k:n - k] *= 1 - f
        out[k:n - k, n - 1 - k] *= 1 - f
    return out


def room_textures():
    rng = np.random.default_rng(7)
    n = 64
    yy, xx = np.mgrid[0:n, 0:n]

    # Wall A: steel panels with rivets and a light strip
    a = np.ones((n, n, 3)) * np.array([88, 98, 120.0])
    a *= (0.92 + 0.08 * rng.random((n, n)))[..., None]
    a[(xx % 32 < 1) | (yy % 32 < 1)] *= 0.45
    a[(xx % 32 == 1) | (yy % 32 == 1)] *= 1.35
    a[((xx % 32 - 5) ** 2 + (yy % 32 - 5) ** 2 < 4) | ((xx % 32 - 27) ** 2 + (yy % 32 - 27) ** 2 < 4)] *= 1.5
    a[(yy >= 45) & (yy < 50)] = LIGHTBLUE

    # Wall B: bricks in SHaRC violet
    row = yy // 8
    bx = (xx + (row % 2) * 8) % 16
    b = np.ones((n, n, 3)) * np.array([104, 60, 168.0])
    tone = rng.random((8, 5))[row, ((xx + (row % 2) * 8) // 16)]
    b *= (0.75 + 0.4 * tone + 0.08 * rng.random((n, n)))[..., None]
    b[(yy % 8 == 0) | (bx == 0)] = (48, 38, 70)

    # Floor: checker tiles; ceiling: dark grid with orange lamps
    chk = ((xx // 32) ^ (yy // 32)) & 1
    f = np.where(chk[..., None], np.array([150, 156, 170.0]), np.array([52, 60, 84.0]))
    f *= (0.9 + 0.1 * rng.random((n, n)))[..., None]
    f[(xx % 32 == 0) | (yy % 32 == 0)] *= 0.6
    c = np.ones((n, n, 3)) * np.array([34, 38, 56.0])
    c[(xx % 16 == 0) | (yy % 16 == 0)] = (62, 70, 96)
    c[(abs(xx - 32) < 6) & (abs(yy - 32) < 12)] = ORANGE
    return [a, b, f, c]


def build(small):
    polys = svg_polygons(SVG)
    sizes = (64,) if small else (64, 128)
    room = room_textures()
    faces = {n: [bevel(blend(circuit_board(n, bg, i), fg, mark_mask(n, polys)))
                 for i, (bg, fg) in enumerate(FACES)] for n in sizes}
    tiles = room + [t for n in sizes for t in faces[n]]
    flat = np.concatenate([np.clip(t, 0, 255).reshape(-1, 3) for t in tiles]).astype(np.uint8)

    # One palette for every texture at every shade. Quantise full-bright and
    # shaded copies together so the dark end gets entries too.
    shades = [1.0 - 0.78 * k / (LEVELS - 1) for k in range(LEVELS)]
    sample = np.concatenate([(flat * s).astype(np.uint8) for s in shades])
    side = int(np.ceil(np.sqrt(len(sample))))
    sheet = np.zeros((side * side, 3), np.uint8)
    sheet[:len(sample)] = sample
    quant = Image.fromarray(sheet.reshape(side, side, 3)).quantize(256, Image.Quantize.MEDIANCUT)
    pal = np.array(quant.getpalette("RGB") + [0] * 768, np.uint8)[:768].reshape(256, 3)

    def nearest(rgb):
        rgb = rgb.astype(np.int32)
        uniq, inv = np.unique(rgb, axis=0, return_inverse=True)
        idx = np.empty(len(uniq), np.uint8)
        w = np.array([3, 5, 2])
        for i in range(0, len(uniq), 4096):
            diff = uniq[i:i + 4096, None] - pal[None].astype(np.int32)
            idx[i:i + 4096] = (diff * diff * w).sum(2).argmin(1)
        return idx[inv.reshape(-1)]

    cmaps = np.stack([nearest((pal * s).astype(np.int32)) for s in shades])
    cmaps[0] = np.arange(256)

    body = bytearray(0x1000)
    body[0:768] = pal.tobytes()
    body[0x400:0x400 + 2048] = cmaps.tobytes()
    for k, t in enumerate(tiles):
        n = t.shape[0]
        idx = nearest(np.clip(t, 0, 255).reshape(-1, 3).astype(np.uint8)).reshape(n, n)
        body += (idx.T if k < 2 else idx).tobytes()      # walls are read by column
    levels = 2 if small else LEVELS
    header = struct.pack("<4s7I", b"SHRC", VERSION, len(body), zlib.crc32(bytes(body)), levels, int(not small), 0, 0)
    return header.ljust(0x100, b"\xff") + bytes(body)


def preview(pack, path):
    body = np.frombuffer(pack[0x100:], np.uint8)
    pal = body[:768].reshape(256, 3)
    sheet = Image.new("RGB", (6 * 136, 2 * 136 + 8), (90, 90, 90))
    for i in range(4):
        t = body[0x1000 + i * 4096:][:4096].reshape(64, 64)
        t = t.T if i < 2 else t
        sheet.paste(Image.fromarray(pal[t]).resize((128, 128), Image.Resampling.NEAREST), (4 + i * 136, 4))
    for i in range(6):
        t = body[0xB000 + i * 16384:][:16384].reshape(128, 128)
        sheet.paste(Image.fromarray(pal[t]), (4 + i * 136, 140))
    sheet.save(path)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=FPGA / "demo" / "raycaster_assets.bin")
    ap.add_argument("--preview", type=Path, help="also write a contact sheet of the textures")
    ap.add_argument("--small", type=Path, help="write only a reduced pack for simulation, here")
    a = ap.parse_args()
    if a.small:
        pack = build(True)
        a.small.write_bytes(pack)
        print(f"{a.small}: {len(pack)} bytes")
        return
    pack = build(False)
    a.out.write_bytes(pack)
    print(f"{a.out}: {len(pack)} bytes")
    if a.preview:
        preview(pack, a.preview)


if __name__ == "__main__":
    main()
