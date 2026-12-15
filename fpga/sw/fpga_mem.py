"""How a RAM image maps onto the FPGA build's eight block RAMs.

RAM is 8 KiB as two banks of four byte lanes (hw/rtl/ram_ss.sv). gen_sram[k]
holds byte lane k % 4 of bank k / 4, and each lane is one RAMB18E1 in 2048 x 9
mode with the first 1024 entries used (fpga/rtl/sram1024x8_ramb18.v):

    byte address b  ->  word w = b // 4, lane = b % 4, bank = w // 1024
                        BRAM k = bank * 4 + lane, entry e = w % 1024

RISC-V is little-endian, so lane 0 holds the low byte of each 32-bit word.

RAMB18E1 INIT layout in x9 mode (UG473): the 16 Kib data array is INIT_00
(bits 255:0) to INIT_3F, and entry e occupies data bits [8e+7 : 8e]; the
ninth (parity) bit is in INITP_xx and unused here.
"""

from pathlib import Path

RAM_BYTES = 8192
WORDS_PER_BANK = 1024
NUM_BRAMS = 8


def load_image(path):
    data = Path(path).read_bytes()
    if len(data) > RAM_BYTES:
        raise ValueError(f"{path}: {len(data)} bytes, RAM is {RAM_BYTES}")
    return data + bytes(RAM_BYTES - len(data))


def words(image):
    """32-bit little-endian words, word 0 first."""
    return [int.from_bytes(image[i:i + 4], "little") for i in range(0, len(image), 4)]


def lane_bytes(image, k):
    """The 1024 bytes BRAM k holds, entry 0 first."""
    bank, lane = divmod(k, 4)
    base = bank * WORDS_PER_BANK * 4
    return bytes(image[base + 4 * e + lane] for e in range(WORDS_PER_BANK))


def ramb18_inits(lane):
    """INIT_00..INIT_3F for one BRAM, as {name: 64-hex-digit string}."""
    out = {}
    for n in range(64):
        chunk = lane[n * 32:(n + 1) * 32]          # 32 entries x 8 bits = 256 bits
        value = int.from_bytes(chunk, "little")    # entry 0 in bits 7:0
        out[f"INIT_{n:02X}"] = f"{value:064X}"
    return out


def write_mem(image, path):
    """An updatemem .mem file: one block at address 0, one 32-bit word per line."""
    lines = ["@00000000"] + [f"{w:08X}" for w in words(image)]
    Path(path).write_text("\n".join(lines) + "\n")


def _self_check():
    img = bytes((i * 7 + (i >> 8)) & 0xFF for i in range(RAM_BYTES))
    for k in range(NUM_BRAMS):
        lane = lane_bytes(img, k)
        inits = ramb18_inits(lane)
        bits = 0
        for n in range(64):
            bits |= int(inits[f"INIT_{n:02X}"], 16) << (256 * n)
        for e in range(WORDS_PER_BANK):
            bank, ln = divmod(k, 4)
            assert (bits >> (8 * e)) & 0xFF == img[bank * 4096 + 4 * e + ln], (k, e)
    w = words(img)
    assert w[1] == int.from_bytes(img[4:8], "little")
    return True


if __name__ == "__main__":
    print("fpga_mem self-check:", "ok" if _self_check() else "FAILED")
