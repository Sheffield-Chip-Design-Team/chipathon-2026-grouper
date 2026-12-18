"""V-QSPI-CHK-018 (GRPR-QSPI-002): ahb_qspi reads a N25Q032A NOR flash on
CE_N[1], in single-bit and in quad mode, against a behavioural model of the
part (hw/tb/models/n25q032a.py) rather than a scripted responder.

Single-bit: READ ID through CMD, READ (0x03) through the memory-mapped
window, FAST READ (0x0B, 8 dummy clocks) through CMD. Then the flash is
switched to its quad I/O protocol over the CMD path (WREN + WRITE ENHANCED
VOLATILE CONFIG), and the block, in QUAD_MODE, reads it through the window
with 0xEB and MEMCFG.DUMMY = 10 (the part's default), then again after the
part's dummy count is changed to 6 through WRITE VOLATILE CONFIG.
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

from hw.tb.models.n25q032a import ID, N25Q032A
from hw.tb.qspi.test_qspi import (
    CTRL_FLASH_WRITE_EN,
    CTRL_QUAD_MODE,
    HCLK_PERIOD_NS,
    REG_ADDR,
    REG_CMD,
    REG_CTRL,
    REG_DATA,
    REG_MEMCFG,
    REG_STATUS,
    STATUS_BUSY,
    STATUS_DONE,
    STATUS_RX_VALID,
    make_cmd,
    make_memcfg,
    mapped_read,
    read_reg,
    reset_dut,
    wait_status,
    write_reg,
)


def word(flash, addr):
    return int.from_bytes(flash.mem[addr:addr + 4], "little")


async def set_ctrl(dut, value):
    """CTRL writes while BUSY (an open window stream) are ignored with
    CFG_ERR, so wait for the stream to close first, as firmware must."""
    await wait_status(dut, STATUS_BUSY, 0)
    await write_reg(dut, REG_CTRL, value)
    got = await read_reg(dut, REG_CTRL)
    assert got & 0xFFFF == value & 0xFFFF, f"CTRL {got:#x} after writing {value:#x}"


async def cmd(dut, opcode, **kw):
    # A window read leaves its stream open (CE# low) for a while; a START
    # then is refused as busy (CFG_ERR), as firmware would see too.
    await wait_status(dut, STATUS_BUSY, 0)
    await write_reg(dut, REG_STATUS, 0xFFFFFFFC)            # clear every W1C flag
    await write_reg(dut, REG_CMD, make_cmd(opcode, start=True, target=1, **kw))
    for _ in range(300):
        status = await read_reg(dut, REG_STATUS)
        if status & (STATUS_DONE | 0x70):
            break
    assert not status & 0x70, f"CMD 0x{opcode:02x} {kw} refused: STATUS {status:#x}"
    data = None
    if status & STATUS_RX_VALID:
        data = await read_reg(dut, REG_DATA)
    await write_reg(dut, REG_STATUS, STATUS_DONE | STATUS_RX_VALID)
    return data


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def test_n25q032a_single_and_quad_reads(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)
    flash = N25Q032A(dut, ce_bit=1).start()
    rng = random.Random(18)
    addrs = [0, 4, 0x3FFFFC] + [rng.randrange(0, 1 << 22, 4) for _ in range(5)]

    # --- extended (single-bit) SPI ---------------------------------------
    await set_ctrl(dut, 1 << 8)                  # CLKDIV 1, mode 0
    got = await cmd(dut, 0x9F, read=True, data_en=True)
    assert got == int.from_bytes(bytes(ID), "little"), f"READ ID {got:#010x}"

    await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=0))
    for a in addrs:
        value, hresp, _ = await mapped_read(dut, a)
        assert hresp == 0, f"READ 0x03 at {a:#x} errored"
        assert value == word(flash, a), f"READ at {a:#x}: {value:#010x}, flash {word(flash, a):#010x}"

    for a in addrs[:3]:
        await write_reg(dut, REG_ADDR, a)
        got = await cmd(dut, 0x0B, read=True, addr_en=True, data_en=True, dummy=8)
        assert got == word(flash, a), f"FAST READ at {a:#x}: {got:#010x}"

    # --- switch the part to quad I/O (writes need FLASH_WRITE_EN) ----------
    await set_ctrl(dut, CTRL_FLASH_WRITE_EN | (1 << 8))
    await cmd(dut, 0x06)
    await write_reg(dut, REG_DATA, 0x5F)                    # EVCR bit 7 = 0
    await cmd(dut, 0x61, data_en=True)
    assert flash.quad, f"flash still in extended SPI ({flash.commands[-3:]}, {flash.errors})"

    # --- quad: the block in QUAD_MODE, 0xEB through the window --------------
    await set_ctrl(dut, CTRL_QUAD_MODE)          # CLKDIV 0, as the SoC runs it
    got = await cmd(dut, 0xAF, read=True, data_en=True)
    assert got == int.from_bytes(bytes(ID), "little"), f"MULTIPLE I/O READ ID {got:#010x}"
    for dummy in (10, 6):
        if dummy != 10:
            await set_ctrl(dut, CTRL_QUAD_MODE | CTRL_FLASH_WRITE_EN)
            await cmd(dut, 0x06)
            await write_reg(dut, REG_DATA, (dummy << 4) | 0xB)
            await cmd(dut, 0x81, data_en=True)
            await set_ctrl(dut, CTRL_QUAD_MODE)
        await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=dummy))
        for a in addrs:
            value, hresp, _ = await mapped_read(dut, a)
            assert hresp == 0, f"quad read at {a:#x} errored"
            assert value == word(flash, a), (
                f"quad read (dummy {dummy}) at {a:#x}: {value:#010x}, flash {word(flash, a):#010x}")

    await ClockCycles(dut.HCLK, 10)
    ops = sorted({(op, proto) for op, _, proto in flash.commands})
    assert (0x03, "extended") in ops and (0xEB, "quad") in ops, f"commands seen: {ops}"
    assert not flash.errors, f"flash model: {flash.errors[:4]}"
