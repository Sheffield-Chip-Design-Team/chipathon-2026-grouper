"""Directed tests for the reviewed AHB QSPI implementation."""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, First, RisingEdge, Timer, ValueChange, with_timeout
from cocotb.utils import get_sim_time

from hw.tb.tb_utils.ahb_utils import (
    HSIZE_BYTE,
    HSIZE_HALF,
    HSIZE_WORD,
    HTRANS_IDLE,
    HTRANS_NONSEQ,
    ahb_read,
    ahb_write,
)

# Register map
REG_CTRL = 0x00
REG_CMD = 0x04
REG_STATUS = 0x08
REG_ADDR = 0x0C
REG_DATA = 0x10
REG_MEMCFG = 0x14

# MEMCFG: memory-window target and QPI read wait cycles. Resets to PSRAM, 6.
MEMCFG_TARGET_NOR = 1 << 0
MEMCFG_DUMMY_SHIFT = 8
MEMCFG_RESET = 6 << MEMCFG_DUMMY_SHIFT

# CTRL
CTRL_CPHA = 1 << 0
CTRL_CPOL = 1 << 1
CTRL_QUAD_MODE = 1 << 2
CTRL_FLASH_WRITE_EN = 1 << 3
CTRL_IE_DONE = 1 << 4
CTRL_IE_ERR = 1 << 5
CTRL_CLKDIV_SHIFT = 8

# CMD
CMD_START = 1 << 0
CMD_DIR = 1 << 1
CMD_ADDR_EN = 1 << 2
CMD_DATA_EN = 1 << 3
CMD_TARGET = 1 << 4
CMD_DUMMY_SHIFT = 8
CMD_OPCODE_SHIFT = 16

# STATUS
STATUS_BUSY = 1 << 0
STATUS_INIT_DONE = 1 << 1
STATUS_DONE = 1 << 2
STATUS_RX_VALID = 1 << 3
STATUS_CFG_ERR = 1 << 4
STATUS_WRITE_BLOCKED = 1 << 5
STATUS_ADDR_ERR = 1 << 6

HCLK_PERIOD_NS = 10


def make_memcfg(*, target=0, dummy=0):
    return (MEMCFG_TARGET_NOR if target else 0) | (dummy << MEMCFG_DUMMY_SHIFT)


def expect_oe(dut, *, quad, driving):
    """SIO output enables while selected. Single-bit mode drives SIO0 only
    when sending, and always holds SIO2/SIO3 (WP#/HOLD#) high."""
    oe = int(dut.qspi_sio_oe.value)
    if quad:
        assert oe == (0b1111 if driving else 0b0000), f"oe=0b{oe:04b}"
    else:
        assert oe == (0b1101 if driving else 0b1100), f"oe=0b{oe:04b}"
        assert (int(dut.qspi_sio_o.value) >> 2) & 0b11 == 0b11, "WP#/HOLD# not high"


def make_cmd(opcode, *, start=False, read=False, addr_en=False, data_en=False, target=0, dummy=0):
    value = ((opcode & 0xFF) << CMD_OPCODE_SHIFT) | ((dummy & 0xFF) << CMD_DUMMY_SHIFT)
    if start:
        value |= CMD_START
    if read:
        value |= CMD_DIR
    if addr_en:
        value |= CMD_ADDR_EN
    if data_en:
        value |= CMD_DATA_EN
    if target:
        value |= CMD_TARGET
    return value


def ahb_word_to_wire(value):
    """Return the serial byte order for one little-endian 32-bit AHB word."""
    return int.from_bytes((value & 0xFFFFFFFF).to_bytes(4, "little"), "big")

def align_ahb_write(value, address, size):
    if size == HSIZE_BYTE:
        return (value & 0xFF) << (8 * (address & 0x3))

    if size == HSIZE_HALF:
        return (value & 0xFFFF) << (16 if (address & 0x2) else 0)

    return value & 0xFFFFFFFF


def subword_to_wire(value, size_bytes):
    mask = (1 << (size_bytes * 8)) - 1
    return int.from_bytes((value & mask).to_bytes(size_bytes, "little"), "big")


async def reset_dut(dut):
    dut.HRESETn.value = 0
    dut.HADDR.value = 0
    dut.HBURST.value = 0
    dut.HMASTLOCK.value = 0
    dut.HPROT.value = 0
    dut.HSIZE.value = HSIZE_WORD
    dut.HTRANS.value = HTRANS_IDLE
    dut.HWDATA.value = 0
    dut.HWRITE.value = 0
    dut.HREADYIN.value = 1
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 0
    dut.HMEMADDR.value = 0

    dut.qspi_sio_i.value = 0

    for _ in range(5):
        await RisingEdge(dut.HCLK)

    dut.HRESETn.value = 1
    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")


async def write_reg(dut, address, value, size=HSIZE_WORD, expected_hresp=0):
    hresp = await ahb_write(dut, address, value, size=size)
    assert hresp == expected_hresp
    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")


async def read_reg(dut, address, size=HSIZE_WORD, expected_hresp=0):
    value, hresp = await ahb_read(dut, address, size=size)
    assert hresp == expected_hresp
    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")
    return value

async def mapped_write(dut, address, value, size=HSIZE_WORD):
    await RisingEdge(dut.HCLK)

    dut.HADDR.value = address & 0xFFF
    dut.HMEMADDR.value = address
    dut.HSIZE.value = size
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 1
    dut.HWDATA.value = align_ahb_write(value, address, size)
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 1
    dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)

    dut.HTRANS.value = HTRANS_IDLE
    dut.HWRITE.value = 0
    dut.HMEMSEL.value = 0

    await Timer(1, unit="ps")

    saw_wait = int(dut.HREADYOUT.value) == 0

    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")

    hresp = int(dut.HRESP.value)

    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")

    return hresp, saw_wait


async def mapped_read(dut, address, size=HSIZE_WORD):
    await RisingEdge(dut.HCLK)

    dut.HADDR.value = address & 0xFFF
    dut.HMEMADDR.value = address
    dut.HSIZE.value = size
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 0
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 1
    dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)

    dut.HTRANS.value = HTRANS_IDLE
    dut.HMEMSEL.value = 0

    await Timer(1, unit="ps")

    saw_wait = int(dut.HREADYOUT.value) == 0

    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")

    value = int(dut.HRDATA.value)
    hresp = int(dut.HRESP.value)

    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")

    return value, hresp, saw_wait

async def drive_foreign_address_phase(dut):
    """Put the next address phase on the bus the way a CPU does: a word
    transfer to another slave, so HSEL/HMEMSEL are low but HSIZE and HMEMADDR
    (the interconnect's HADDR - base) change under the current data phase."""
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HSIZE.value = HSIZE_WORD
    dut.HWRITE.value = 0
    dut.HADDR.value = 0x000
    dut.HMEMADDR.value = 0x7FFFFC
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 0


async def mapped_read_pair(dut, first_address, second_address, size=HSIZE_WORD, cpu_like=False):
    await RisingEdge(dut.HCLK)

    dut.HADDR.value = first_address & 0xFFF
    dut.HMEMADDR.value = first_address
    dut.HSIZE.value = size
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 0
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 1
    dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)

    dut.HADDR.value = second_address & 0xFFF
    dut.HMEMADDR.value = second_address
    dut.HTRANS.value = HTRANS_NONSEQ

    await Timer(1, unit="ps")

    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")

    first_value = int(dut.HRDATA.value)

    await RisingEdge(dut.HCLK)

    if cpu_like:
        drive_foreign_address_phase(dut)
    else:
        dut.HTRANS.value = HTRANS_IDLE
        dut.HMEMSEL.value = 0

    await Timer(1, unit="ps")

    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")

    second_value = int(dut.HRDATA.value)

    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")

    return first_value, second_value

async def mapped_write_pair(dut, first_address, first_value, second_address, second_value, size=HSIZE_WORD, cpu_like=False):
    await RisingEdge(dut.HCLK)

    dut.HADDR.value = first_address & 0xFFF
    dut.HMEMADDR.value = first_address
    dut.HSIZE.value = size
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 1
    dut.HWDATA.value = align_ahb_write(first_value, first_address, size)
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 1
    dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)

    dut.HADDR.value = second_address & 0xFFF
    dut.HMEMADDR.value = second_address
    dut.HTRANS.value = HTRANS_NONSEQ

    await Timer(1, unit="ps")

    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")

    await RisingEdge(dut.HCLK)

    if cpu_like:
        drive_foreign_address_phase(dut)
        dut.HWRITE.value = 1
    else:
        dut.HTRANS.value = HTRANS_IDLE
        dut.HMEMSEL.value = 0
    dut.HWDATA.value = align_ahb_write(second_value, second_address, size)

    await Timer(1, unit="ps")

    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")

    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")

async def wait_status(dut, mask, expected, max_reads=300):
    last = 0
    for _ in range(max_reads):
        last = await read_reg(dut, REG_STATUS)
        if (last & mask) == (expected & mask):
            return last

    raise AssertionError(
        f"STATUS timeout: mask=0x{mask:08x} expected=0x{expected:08x} last=0x{last:08x}"
    )


async def wait_ce(dut, value):
    while int(dut.qspi_ce_n_o.value) != value:
        await ValueChange(dut.qspi_ce_n_o)
    await Timer(1, unit="ps")


def groups_to_int(groups, width):
    value = 0
    mask = (1 << width) - 1
    for group in groups:
        value = (value << width) | (group & mask)
    return value


async def capture_tx_groups(dut, count, *, quad, ce_value, mode3=False):
    """Capture one transmitted command/address/data stream."""
    await wait_ce(dut, ce_value)
    groups = []

    for index in range(count):
        if mode3:
            await FallingEdge(dut.qspi_sck_o)
        else:
            await RisingEdge(dut.qspi_sck_o)

        await Timer(1, unit="ps")
        assert int(dut.qspi_ce_n_o.value) == ce_value

        expect_oe(dut, quad=quad, driving=True)
        if quad:
            groups.append(int(dut.qspi_sio_o.value) & 0xF)
        else:
            groups.append(int(dut.qspi_sio_o.value) & 0x1)

        if (not mode3) and (index != (count - 1)):
            await FallingEdge(dut.qspi_sck_o)

    return groups


async def respond_read(dut, *, opcode_groups, address_groups, dummy_cycles, response, quad, ce_value, size_bytes=4):
    """Capture a mode-0 command/address and drive one 32-bit read response."""
    await wait_ce(dut, ce_value)
    sent = []

    for _ in range(opcode_groups + address_groups):
        await RisingEdge(dut.qspi_sck_o)
        await Timer(1, unit="ps")

        expect_oe(dut, quad=quad, driving=True)
        if quad:
            sent.append(int(dut.qspi_sio_o.value) & 0xF)
        else:
            sent.append(int(dut.qspi_sio_o.value) & 0x1)

        await FallingEdge(dut.qspi_sck_o)

    # Dummy cycles: controller releases the SIO bus.
    for _ in range(dummy_cycles):
        expect_oe(dut, quad=quad, driving=False)
        await RisingEdge(dut.qspi_sck_o)
        await FallingEdge(dut.qspi_sck_o)

    response_bytes = (response & 0xFFFFFFFF).to_bytes(4, "little")[:size_bytes]
    if quad:
        response_groups = [group for byte in response_bytes for group in ((byte >> 4) & 0xF, byte & 0xF)]
    else:
        response_groups = [(byte >> bit) & 1 for byte in response_bytes for bit in range(7, -1, -1)]

    for index, group in enumerate(response_groups):
        dut.qspi_sio_i.value = group if quad else (group << 1)
        await RisingEdge(dut.qspi_sck_o)
        await Timer(1, unit="ps")
        expect_oe(dut, quad=quad, driving=False)

        if index != (len(response_groups) - 1):
            await FallingEdge(dut.qspi_sck_o)

    await wait_ce(dut, 0b11)
    return sent

async def respond_stream_read(dut, *, opcode_groups, address_groups, dummy_cycles, responses, quad, ce_value, size_bytes=4):
    await wait_ce(dut, ce_value)
    sent = []

    for _ in range(opcode_groups + address_groups):
        await RisingEdge(dut.qspi_sck_o)
        await Timer(1, unit="ps")

        expect_oe(dut, quad=quad, driving=True)
        if quad:
            sent.append(int(dut.qspi_sio_o.value) & 0xF)
        else:
            sent.append(int(dut.qspi_sio_o.value) & 0x1)

        await FallingEdge(dut.qspi_sck_o)

    for _ in range(dummy_cycles):
        expect_oe(dut, quad=quad, driving=False)
        await RisingEdge(dut.qspi_sck_o)
        await FallingEdge(dut.qspi_sck_o)

    for response in responses:
        response_bytes = (response & 0xFFFFFFFF).to_bytes(4, "little")[:size_bytes]

        if quad:
            response_groups = [group for byte in response_bytes for group in ((byte >> 4) & 0xF, byte & 0xF)]
        else:
            response_groups = [(byte >> bit) & 1 for byte in response_bytes for bit in range(7, -1, -1)]

        for index, group in enumerate(response_groups):
            dut.qspi_sio_i.value = group if quad else (group << 1)

            await RisingEdge(dut.qspi_sck_o)
            await Timer(1, unit="ps")

            assert int(dut.qspi_ce_n_o.value) == ce_value
            expect_oe(dut, quad=quad, driving=False)

            if index != (len(response_groups) - 1):
                await FallingEdge(dut.qspi_sck_o)

    await wait_ce(dut, 0b11)

    return sent


async def write_expect_two_cycle_error(dut, address, data, size=HSIZE_WORD):
    """Verify the required AHB-Lite two-cycle ERROR response."""
    await RisingEdge(dut.HCLK)

    dut.HADDR.value = address
    dut.HSIZE.value = size
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 1
    dut.HWDATA.value = data
    dut.HSEL.value = 1
    dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)

    dut.HTRANS.value = HTRANS_IDLE
    dut.HSEL.value = 0
    dut.HWRITE.value = 0

    await FallingEdge(dut.HCLK)
    first = (int(dut.HRESP.value), int(dut.HREADYOUT.value))
    dut.HREADYIN.value = int(dut.HREADYOUT.value)

    await RisingEdge(dut.HCLK)
    await FallingEdge(dut.HCLK)
    second = (int(dut.HRESP.value), int(dut.HREADYOUT.value))
    dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)
    await Timer(1, unit="ps")

    assert first == (1, 0)
    assert second == (1, 1)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_register_map_sizes_and_ahb_error(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    assert await read_reg(dut, REG_CTRL) == 0
    assert await read_reg(dut, REG_CMD) == 0
    assert await read_reg(dut, REG_STATUS) == 0
    assert await read_reg(dut, REG_ADDR) == 0
    assert await read_reg(dut, REG_DATA) == 0
    assert await read_reg(dut, REG_MEMCFG) == MEMCFG_RESET

    # Existing register byte/halfword behaviour.
    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_DONE | CTRL_IE_ERR, size=HSIZE_BYTE)
    await write_reg(dut, REG_CTRL + 1, 3 << 8, size=HSIZE_BYTE)
    await write_reg(dut, REG_CMD, CMD_ADDR_EN | CMD_DATA_EN, size=HSIZE_BYTE)
    await write_reg(dut, REG_CMD + 1, 4 << 8, size=HSIZE_BYTE)
    await write_reg(dut, REG_CMD + 2, 0xA6 << 16, size=HSIZE_BYTE)
    await write_reg(dut, REG_ADDR, 0x0000_BEEF, size=HSIZE_HALF)
    await write_reg(dut, REG_ADDR + 2, 0x12 << 16, size=HSIZE_BYTE)

    assert await read_reg(dut, REG_CTRL) == CTRL_QUAD_MODE | CTRL_IE_DONE | CTRL_IE_ERR | (3 << CTRL_CLKDIV_SHIFT)
    assert await read_reg(dut, REG_CMD) == (0xA6 << CMD_OPCODE_SHIFT) | (4 << CMD_DUMMY_SHIFT) | CMD_ADDR_EN | CMD_DATA_EN
    assert await read_reg(dut, REG_ADDR) == 0x12_BEEF

    # GRPR-QSPI-022: DATA is a complete 32-bit AHB register.
    await write_reg(dut, REG_DATA, 0x1122_3344)
    assert await read_reg(dut, REG_DATA) == 0x1122_3344

    # Byte access updates only the addressed byte lane.
    await write_reg(dut, REG_DATA + 1, 0x0000_AA00, size=HSIZE_BYTE)
    assert await read_reg(dut, REG_DATA) == 0x1122_AA44
    data_byte1 = await read_reg(dut, REG_DATA + 1, size=HSIZE_BYTE)
    assert ((data_byte1 >> 8) & 0xFF) == 0xAA

    # Halfword access updates only the addressed halfword lanes.
    await write_reg(dut, REG_DATA + 2, 0xBEEF_0000, size=HSIZE_HALF)
    assert await read_reg(dut, REG_DATA) == 0xBEEF_AA44
    data_half1 = await read_reg(dut, REG_DATA + 2, size=HSIZE_HALF)
    assert ((data_half1 >> 16) & 0xFFFF) == 0xBEEF

    # Existing byte and halfword reads remain legal.
    ctrl_byte1 = await read_reg(dut, REG_CTRL + 1, size=HSIZE_BYTE)
    assert ((ctrl_byte1 >> 8) & 0xFF) == 3
    addr_half = await read_reg(dut, REG_ADDR, size=HSIZE_HALF)
    assert (addr_half & 0xFFFF) == 0xBEEF

    # Existing AHB error behaviour remains unchanged.
    await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=10))
    assert await read_reg(dut, REG_MEMCFG) == make_memcfg(target=1, dummy=10)
    await write_expect_two_cycle_error(dut, 0x18, 0x1234_5678)
    await write_expect_two_cycle_error(dut, REG_CTRL + 1, 0, size=HSIZE_HALF)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_single_spi_bare_opcode_and_init_done(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, 0 << CTRL_CLKDIV_SHIFT)
    monitor = cocotb.start_soon(capture_tx_groups(dut, 8, quad=False, ce_value=0b10))
    await write_reg(dut, REG_CMD, make_cmd(0x35, start=True))

    bits = await monitor
    assert groups_to_int(bits, 1) == 0x35

    status = await wait_status(dut, STATUS_DONE | STATUS_INIT_DONE, STATUS_DONE | STATUS_INIT_DONE)
    assert not (status & STATUS_RX_VALID)

    # DONE is W1C. INIT_DONE is read-only.
    await write_reg(dut, REG_STATUS, STATUS_DONE)
    status = await read_reg(dut, REG_STATUS)
    assert not (status & STATUS_DONE)
    assert status & STATUS_INIT_DONE


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_phase_enables(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_ADDR, 0x12_3456)
    await write_reg(dut, REG_DATA, 0x1122_3344)

    # Opcode + address, no DATA phase.
    monitor = cocotb.start_soon(capture_tx_groups(dut, 8, quad=True, ce_value=0b10))
    await write_reg(dut, REG_CMD, make_cmd(0xA1, start=True, addr_en=True))
    groups = await monitor
    assert groups_to_int(groups[:2], 4) == 0xA1
    assert groups_to_int(groups[2:], 4) == 0x12_3456

    await wait_status(dut, STATUS_DONE, STATUS_DONE)
    await write_reg(dut, REG_STATUS, STATUS_DONE)

    # Opcode + one complete 32-bit DATA word, no address phase.
    monitor = cocotb.start_soon(capture_tx_groups(dut, 10, quad=True, ce_value=0b10))
    await write_reg(dut, REG_CMD, make_cmd(0xB2, start=True, data_en=True))
    groups = await monitor
    assert groups_to_int(groups[:2], 4) == 0xB2
    assert groups_to_int(groups[2:], 4) == ahb_word_to_wire(0x1122_3344)

    await wait_status(dut, STATUS_DONE, STATUS_DONE)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_quad_read_with_dummy_mode0(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_DONE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_ADDR, 0x12_3456)
    await write_reg(dut, REG_DATA, 0xDEAD_BEEF)

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=3,
            response=0x1234_5678,
            quad=True,
            ce_value=0b10,
        )
    )
    await write_reg(dut, REG_CMD, make_cmd(0xEB, start=True, read=True, addr_en=True, data_en=True, dummy=3))

    sent = await responder
    assert groups_to_int(sent[:2], 4) == 0xEB
    assert groups_to_int(sent[2:], 4) == 0x12_3456

    await wait_status(dut, STATUS_DONE | STATUS_RX_VALID, STATUS_DONE | STATUS_RX_VALID)
    assert await read_reg(dut, REG_DATA) == 0x1234_5678
    assert int(dut.irq.value) == 1

    await write_reg(dut, REG_STATUS, STATUS_DONE | STATUS_RX_VALID)
    assert int(dut.irq.value) == 0


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_single_spi_read_and_mode3_quad_write(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    # Single-bit SPI 32-bit read, mode 0. NOR target: PSRAM traffic beyond a
    # bare opcode is QPI only (tCEM policy, test_psram_qpi_only_policy).
    await write_reg(dut, REG_CTRL, 0 << CTRL_CLKDIV_SHIFT)
    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=8,
            address_groups=0,
            dummy_cycles=0,
            response=0xA1B2_C3D4,
            quad=False,
            ce_value=0b01,
        )
    )
    await write_reg(dut, REG_CMD, make_cmd(0x9F, start=True, read=True, data_en=True, target=1))

    sent = await responder
    assert groups_to_int(sent, 1) == 0x9F
    await wait_status(dut, STATUS_DONE | STATUS_RX_VALID, STATUS_DONE | STATUS_RX_VALID)
    assert await read_reg(dut, REG_DATA) == 0xA1B2_C3D4
    await write_reg(dut, REG_STATUS, STATUS_DONE | STATUS_RX_VALID)

    # Mode 3 + quad 32-bit write.
    ctrl = CTRL_CPHA | CTRL_CPOL | CTRL_QUAD_MODE | CTRL_IE_DONE | (0 << CTRL_CLKDIV_SHIFT)
    await write_reg(dut, REG_CTRL, ctrl)
    assert int(dut.qspi_sck_o.value) == 1

    await write_reg(dut, REG_ADDR, 0x01_2345)
    await write_reg(dut, REG_DATA, 0x89AB_CDEF)

    monitor = cocotb.start_soon(capture_tx_groups(dut, 16, quad=True, ce_value=0b10, mode3=True))
    await write_reg(dut, REG_CMD, make_cmd(0xA5, start=True, addr_en=True, data_en=True, target=0))
    groups = await monitor

    assert groups_to_int(groups[:2], 4) == 0xA5
    assert groups_to_int(groups[2:8], 4) == 0x01_2345
    assert groups_to_int(groups[8:], 4) == ahb_word_to_wire(0x89AB_CDEF)

    status = await wait_status(dut, STATUS_DONE, STATUS_DONE)
    assert not (status & STATUS_RX_VALID)
    assert int(dut.irq.value) == 1

    await write_reg(dut, REG_STATUS, STATUS_DONE)
    assert int(dut.irq.value) == 0


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_busy_cfg_error_and_w1c(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    original_ctrl = CTRL_IE_ERR | (2 << CTRL_CLKDIV_SHIFT)
    await write_reg(dut, REG_CTRL, original_ctrl)
    # NOR target: single-bit PSRAM reads are refused (tCEM policy).
    await write_reg(dut, REG_CMD, make_cmd(0x03, start=True, read=True, data_en=True, dummy=20, target=1))
    await wait_status(dut, STATUS_BUSY, STATUS_BUSY)

    # CTRL write while BUSY is ignored.
    await write_reg(dut, REG_CTRL, CTRL_CPHA | CTRL_CPOL | CTRL_IE_ERR | (7 << CTRL_CLKDIV_SHIFT))

    # START while BUSY is rejected.
    await write_reg(dut, REG_CMD, make_cmd(0x99, start=True))

    status = await read_reg(dut, REG_STATUS)
    assert status & STATUS_CFG_ERR
    assert int(dut.irq.value) == 1
    assert await read_reg(dut, REG_CTRL) == original_ctrl

    await write_reg(dut, REG_STATUS, STATUS_CFG_ERR)
    status = await read_reg(dut, REG_STATUS)
    assert not (status & STATUS_CFG_ERR)
    assert int(dut.irq.value) == 0

    await wait_status(dut, STATUS_DONE, STATUS_DONE)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_flash_write_protection(dut):
    """GRPR-QSPI-012 / review F5, F6, F7. Without FLASH_WRITE_EN a NOR command
    that writes data, or whose opcode is not a read-only one (erase, program,
    write enable), is refused: OKAY on the bus, WRITE_BLOCKED, nothing on the
    wires, and CMD left as it was."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_ERR)
    await write_reg(dut, REG_DATA, 0x5566_7788)
    await write_reg(dut, REG_ADDR, 0x00_1000)
    baseline = make_cmd(0x03, read=True, addr_en=True, data_en=True, target=1)
    await write_reg(dut, REG_CMD, baseline)

    blocked = [
        make_cmd(0x02, start=True, data_en=True, target=1),               # page program
        make_cmd(0x20, start=True, addr_en=True, target=1),               # subsector erase
        make_cmd(0xD8, start=True, addr_en=True, target=1),               # sector erase
        make_cmd(0xC7, start=True, target=1),                             # bulk erase
        make_cmd(0x06, start=True, target=1),                             # write enable
        make_cmd(0x01, start=True, data_en=True, target=1),               # write status
        make_cmd(0x20, start=True, read=True, addr_en=True, data_en=True, target=1),  # erase opcode disguised as a read
    ]
    for cmd in blocked:
        await write_reg(dut, REG_CMD, cmd)          # OKAY, not ERROR (F7)
        status = await read_reg(dut, REG_STATUS)
        assert not (status & STATUS_BUSY), f"CMD 0x{cmd:08x} started"
        assert status & STATUS_WRITE_BLOCKED, f"CMD 0x{cmd:08x} not blocked"
        assert int(dut.qspi_ce_n_o.value) == 0b11
        assert int(dut.irq.value) == 1
        assert await read_reg(dut, REG_CMD) == baseline, "refused START changed CMD (F6)"
        await write_reg(dut, REG_STATUS, STATUS_WRITE_BLOCKED)
        assert int(dut.irq.value) == 0

    # A read-only command runs without FLASH_WRITE_EN.
    monitor = cocotb.start_soon(capture_tx_groups(dut, 2, quad=True, ce_value=0b01))
    await write_reg(dut, REG_CMD, make_cmd(0x66, start=True, target=1))
    assert groups_to_int(await monitor, 4) == 0x66
    await wait_status(dut, STATUS_DONE, STATUS_DONE)
    assert not (await read_reg(dut, REG_STATUS) & STATUS_WRITE_BLOCKED)
    await write_reg(dut, REG_STATUS, STATUS_DONE)

    # Enable NOR writes and retry the program.
    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_FLASH_WRITE_EN)
    monitor = cocotb.start_soon(capture_tx_groups(dut, 10, quad=True, ce_value=0b01))
    await write_reg(dut, REG_CMD, blocked[0])

    groups = await monitor
    assert groups_to_int(groups[:2], 4) == 0x02
    assert groups_to_int(groups[2:], 4) == ahb_word_to_wire(0x5566_7788)

    await wait_status(dut, STATUS_DONE, STATUS_DONE)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_address_error_and_invalid_spi_mode(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_ERR)
    await write_reg(dut, REG_ADDR, 0x80_0000)
    await write_reg(dut, REG_CMD, make_cmd(0x03, start=True, addr_en=True))

    status = await read_reg(dut, REG_STATUS)
    assert not (status & STATUS_BUSY)
    assert status & STATUS_ADDR_ERR
    assert int(dut.irq.value) == 1
    assert await read_reg(dut, REG_CMD) == 0, "refused START changed CMD (F6)"

    await write_reg(dut, REG_STATUS, STATUS_ADDR_ERR)

    # CPHA != CPOL is neither mode 0 nor mode 3.
    await write_reg(dut, REG_CTRL, CTRL_CPHA | CTRL_IE_ERR)
    await write_reg(dut, REG_ADDR, 0x01_0000)
    await write_reg(dut, REG_CMD, make_cmd(0x66, start=True))

    status = await read_reg(dut, REG_STATUS)
    assert not (status & STATUS_BUSY)
    assert status & STATUS_CFG_ERR
    assert int(dut.irq.value) == 1

    await write_reg(dut, REG_STATUS, STATUS_CFG_ERR)
    assert int(dut.irq.value) == 0


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_minimum_cs_high_interval(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    clkdiv = 1
    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_DONE | (clkdiv << CTRL_CLKDIV_SHIFT))
    # NOR target: PSRAM commands must run at CLKDIV 0 (tCEM), and this test
    # needs a slower SCK. 0x66 (reset enable) is allowed without FLASH_WRITE_EN.
    await write_reg(dut, REG_CMD, make_cmd(0x66, target=1))
    await write_reg(dut, REG_CMD, make_cmd(0x66, start=True, target=1))

    await wait_ce(dut, 0b01)
    await wait_ce(dut, 0b11)
    ce_high_time = int(get_sim_time(unit="ns"))

    await RisingEdge(dut.irq)
    done_time = int(get_sim_time(unit="ns"))
    minimum_expected = 2 * (clkdiv + 1) * HCLK_PERIOD_NS

    assert (done_time - ce_high_time) >= minimum_expected

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_psram_read_write(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))

    # TARGET=0 selects PSRAM. DUMMY=2 is used here only to make the
    # read dummy phase directly observable in the directed test.
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=2))

    address = 0x001234
    write_data = 0x11223344

    monitor = cocotb.start_soon(capture_tx_groups(dut, 16, quad=True, ce_value=0b10))

    hresp, saw_wait = await mapped_write(dut, address, write_data)

    groups = await monitor

    assert saw_wait
    assert hresp == 0
    assert groups_to_int(groups[:2], 4) == 0x02
    assert groups_to_int(groups[2:8], 4) == address
    assert groups_to_int(groups[8:], 4) == ahb_word_to_wire(write_data)

    read_address = 0x001238
    response = 0xA1B2C3D4

    await write_reg(dut, REG_DATA, 0x12345678)

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            response=response,
            quad=True,
            ce_value=0b10,
        )
    )

    value, hresp, saw_wait = await mapped_read(dut, read_address)

    sent = await responder

    assert saw_wait
    assert hresp == 0
    assert groups_to_int(sent[:2], 4) == 0xEB
    assert groups_to_int(sent[2:], 4) == read_address
    assert value == response
    assert await read_reg(dut, REG_DATA) == 0x12345678

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_nor_read_and_write_rejection(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_ERR | (0 << CTRL_CLKDIV_SHIFT))

    # TARGET=1 selects NOR.
    await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=3))

    address = 0x002000
    response = 0x55667788

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=3,
            response=response,
            quad=True,
            ce_value=0b01,
        )
    )

    value, hresp, saw_wait = await mapped_read(dut, address)

    sent = await responder

    assert saw_wait
    assert hresp == 0
    assert groups_to_int(sent[:2], 4) == 0xEB
    assert groups_to_int(sent[2:], 4) == address
    assert value == response

    # NOR writes are not supported through the mapped path.
    hresp, saw_wait = await mapped_write(dut, address, 0xDEADBEEF)

    assert saw_wait
    assert hresp == 1
    assert int(dut.qspi_ce_n_o.value) == 0b11

    status = await read_reg(dut, REG_STATUS)

    assert status & STATUS_WRITE_BLOCKED
    assert int(dut.irq.value) == 1

    await write_reg(dut, REG_STATUS, STATUS_WRITE_BLOCKED)

    assert int(dut.irq.value) == 0

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_nor_address_limit(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | CTRL_IE_ERR)
    await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=0))

    value, hresp, saw_wait = await mapped_read(dut, 0x400000)

    assert saw_wait
    assert hresp == 1
    assert value == 0
    assert int(dut.qspi_ce_n_o.value) == 0b11

    status = await read_reg(dut, REG_STATUS)

    assert status & STATUS_ADDR_ERR

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_psram_sequential_reads_stream(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=2))

    first_address = 0x001200
    second_address = first_address + 4

    responder = cocotb.start_soon(
        respond_stream_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            responses=[0x11223344, 0x55667788],
            quad=True,
            ce_value=0b10,
        )
    )

    first_value, second_value = await mapped_read_pair(dut, first_address, second_address)
    sent = await responder

    assert groups_to_int(sent[:2], 4) == 0xEB
    assert groups_to_int(sent[2:], 4) == first_address
    assert first_value == 0x11223344
    assert second_value == 0x55667788

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_psram_sequential_writes_stream(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=0))

    first_address = 0x002000
    second_address = first_address + 4
    first_value = 0x12345678
    second_value = 0xA1B2C3D4

    monitor = cocotb.start_soon(capture_tx_groups(dut, 24, quad=True, ce_value=0b10))

    await mapped_write_pair(dut, first_address, first_value, second_address, second_value)

    groups = await monitor

    assert groups_to_int(groups[:2], 4) == 0x02
    assert groups_to_int(groups[2:8], 4) == first_address
    assert groups_to_int(groups[8:16], 4) == ahb_word_to_wire(first_value)
    assert groups_to_int(groups[16:24], 4) == ahb_word_to_wire(second_value)

    await wait_ce(dut, 0b11)

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_no_stream_across_top(dut):
    """The window address wraps from 0x7F_FFFF to 0, but a PSRAM burst past its
    last address is not specified (APS6404L Rev 2.3, A[22:0] only): a write at
    the top word followed by one at 0 must run as two transfers, each with its
    own address, never as one stream on to device address 0x80_0000."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=0))

    top_address = 0x7FFFFC
    first_value = 0x0BADF00D
    second_value = 0xC0FFEE11

    async def capture_two_transfers():
        first = await capture_tx_groups(dut, 16, quad=True, ce_value=0b10)
        await wait_ce(dut, 0b11)
        second = await capture_tx_groups(dut, 16, quad=True, ce_value=0b10)
        return first, second

    monitor = cocotb.start_soon(capture_two_transfers())

    await mapped_write_pair(dut, top_address, first_value, 0x000000, second_value)

    first, second = await monitor

    assert groups_to_int(first[:2], 4) == 0x02
    assert groups_to_int(first[2:8], 4) == top_address
    assert groups_to_int(first[8:16], 4) == ahb_word_to_wire(first_value)
    assert groups_to_int(second[:2], 4) == 0x02
    assert groups_to_int(second[2:8], 4) == 0x000000
    assert groups_to_int(second[8:16], 4) == ahb_word_to_wire(second_value)

    await wait_ce(dut, 0b11)

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_nor_sequential_reads_stream(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=3))

    first_address = 0x003000
    second_address = first_address + 4

    responder = cocotb.start_soon(
        respond_stream_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=3,
            responses=[0x89ABCDEF, 0x10203040],
            quad=True,
            ce_value=0b01,
        )
    )

    first_value, second_value = await mapped_read_pair(dut, first_address, second_address)
    sent = await responder

    assert groups_to_int(sent[:2], 4) == 0xEB
    assert groups_to_int(sent[2:], 4) == first_address
    assert first_value == 0x89ABCDEF
    assert second_value == 0x10203040

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_nonsequential_read_restarts(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=2))

    first_address = 0x001000
    second_address = 0x002000

    async def respond_two_transactions():
        first_sent = await respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            response=0x11112222,
            quad=True,
            ce_value=0b10,
        )

        second_sent = await respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            response=0x33334444,
            quad=True,
            ce_value=0b10,
        )

        return first_sent, second_sent

    responder = cocotb.start_soon(respond_two_transactions())

    first_value, second_value = await mapped_read_pair(dut, first_address, second_address)
    first_sent, second_sent = await responder

    assert groups_to_int(first_sent[:2], 4) == 0xEB
    assert groups_to_int(first_sent[2:], 4) == first_address
    assert groups_to_int(second_sent[:2], 4) == 0xEB
    assert groups_to_int(second_sent[2:], 4) == second_address
    assert first_value == 0x11112222
    assert second_value == 0x33334444

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_psram_subword_accesses(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=2))

    byte_address = 0x001201
    byte_value = 0xA5

    monitor = cocotb.start_soon(capture_tx_groups(dut, 10, quad=True, ce_value=0b10))
    hresp, _ = await mapped_write(dut, byte_address, byte_value, size=HSIZE_BYTE)
    groups = await monitor

    assert hresp == 0
    assert groups_to_int(groups[:2], 4) == 0x02
    assert groups_to_int(groups[2:8], 4) == byte_address
    assert groups_to_int(groups[8:], 4) == byte_value

    half_address = 0x001202
    half_value = 0xBEEF

    monitor = cocotb.start_soon(capture_tx_groups(dut, 12, quad=True, ce_value=0b10))
    hresp, _ = await mapped_write(dut, half_address, half_value, size=HSIZE_HALF)
    groups = await monitor

    assert hresp == 0
    assert groups_to_int(groups[:2], 4) == 0x02
    assert groups_to_int(groups[2:8], 4) == half_address
    assert groups_to_int(groups[8:], 4) == subword_to_wire(half_value, 2)

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            response=0x5A,
            quad=True,
            ce_value=0b10,
            size_bytes=1,
        )
    )

    value, hresp, _ = await mapped_read(dut, 0x001203, size=HSIZE_BYTE)
    await responder

    assert hresp == 0
    assert ((value >> 24) & 0xFF) == 0x5A

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            response=0xCAFE,
            quad=True,
            ce_value=0b10,
            size_bytes=2,
        )
    )

    value, hresp, _ = await mapped_read(dut, half_address, size=HSIZE_HALF)
    await responder

    assert hresp == 0
    assert ((value >> 16) & 0xFFFF) == 0xCAFE

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_nor_subword_reads(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(target=1, dummy=3))

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=3,
            response=0x7C,
            quad=True,
            ce_value=0b01,
            size_bytes=1,
        )
    )

    value, hresp, _ = await mapped_read(dut, 0x003001, size=HSIZE_BYTE)
    await responder

    assert hresp == 0
    assert ((value >> 8) & 0xFF) == 0x7C

    responder = cocotb.start_soon(
        respond_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=3,
            response=0x1357,
            quad=True,
            ce_value=0b01,
            size_bytes=2,
        )
    )

    value, hresp, _ = await mapped_read(dut, 0x003002, size=HSIZE_HALF)
    await responder

    assert hresp == 0
    assert ((value >> 16) & 0xFFFF) == 0x1357

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_sequential_byte_reads_stream(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=2))

    first_address = 0x001300
    second_address = first_address + 1

    responder = cocotb.start_soon(
        respond_stream_read(
            dut,
            opcode_groups=2,
            address_groups=6,
            dummy_cycles=2,
            responses=[0x11, 0x22],
            quad=True,
            ce_value=0b10,
            size_bytes=1,
        )
    )

    first_value, second_value = await mapped_read_pair(
        dut,
        first_address,
        second_address,
        size=HSIZE_BYTE,
    )

    sent = await responder

    assert groups_to_int(sent[:2], 4) == 0xEB
    assert groups_to_int(sent[2:], 4) == first_address
    assert (first_value & 0xFF) == 0x11
    assert ((second_value >> 8) & 0xFF) == 0x22

@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_sequential_halfword_writes_stream(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=0))

    first_address = 0x001400
    second_address = first_address + 2
    first_value = 0x1234
    second_value = 0xABCD

    monitor = cocotb.start_soon(capture_tx_groups(dut, 16, quad=True, ce_value=0b10))

    await mapped_write_pair(
        dut,
        first_address,
        first_value,
        second_address,
        second_value,
        size=HSIZE_HALF,
    )

    groups = await monitor

    assert groups_to_int(groups[:2], 4) == 0x02
    assert groups_to_int(groups[2:8], 4) == first_address
    assert groups_to_int(groups[8:12], 4) == subword_to_wire(first_value, 2)
    assert groups_to_int(groups[12:16], 4) == subword_to_wire(second_value, 2)

    await wait_ce(dut, 0b11)

async def count_sck_while_selected(dut, ce_value):
    """Count SCK rising edges in one CE# assertion."""
    await wait_ce(dut, ce_value)
    edges = 0
    while int(dut.qspi_ce_n_o.value) == ce_value:
        await First(RisingEdge(dut.qspi_sck_o), ValueChange(dut.qspi_ce_n_o))
        await Timer(1, unit="ps")
        if int(dut.qspi_ce_n_o.value) == ce_value and int(dut.qspi_sck_o.value):
            edges += 1
    return edges


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_stream_ignores_next_address_phase_byte_read(dut):
    """QSPI-ISSUE: a streamed transfer's size comes from its own address phase,
    not from the CPU's next one (a word access elsewhere) on the bus beside it."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=2))

    first_address = 0x001300
    responder = cocotb.start_soon(
        respond_stream_read(dut, opcode_groups=2, address_groups=6, dummy_cycles=2,
                            responses=[0x11, 0x22], quad=True, ce_value=0b10, size_bytes=1)
    )
    sck = cocotb.start_soon(count_sck_while_selected(dut, 0b10))

    first_value, second_value = await mapped_read_pair(
        dut, first_address, first_address + 1, size=HSIZE_BYTE, cpu_like=True)
    await responder
    dut.HTRANS.value = HTRANS_IDLE
    edges = await sck

    assert (first_value & 0xFF) == 0x11
    assert ((second_value >> 8) & 0xFF) == 0x22
    # opcode 2 + address 6 + dummy 2 + one byte 2 + one byte 2
    assert edges == 14, f"stream clocked {edges} SCK edges, expected 14"


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_stream_ignores_next_address_phase_halfword_write(dut):
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=0))

    first_address = 0x001400
    sck = cocotb.start_soon(count_sck_while_selected(dut, 0b10))
    monitor = cocotb.start_soon(capture_tx_groups(dut, 16, quad=True, ce_value=0b10))

    await mapped_write_pair(dut, first_address, 0x1234, first_address + 2, 0xABCD,
                            size=HSIZE_HALF, cpu_like=True)
    dut.HTRANS.value = HTRANS_IDLE
    groups = await monitor
    edges = await sck

    assert groups_to_int(groups[8:12], 4) == subword_to_wire(0x1234, 2)
    assert groups_to_int(groups[12:16], 4) == subword_to_wire(0xABCD, 2)
    # opcode 2 + address 6 + two halfwords of 4
    assert edges == 16, f"stream clocked {edges} SCK edges, expected 16"


async def record_transactions(dut, count):
    """Quad groups on SIO at each SCK rising edge, one list per CE# assertion."""
    transactions = []
    for _ in range(count):
        await wait_ce(dut, 0b10)
        groups = []
        while True:
            await First(RisingEdge(dut.qspi_sck_o), ValueChange(dut.qspi_ce_n_o))
            await Timer(1, unit="ps")
            if int(dut.qspi_ce_n_o.value) != 0b10:
                break
            if int(dut.qspi_sck_o.value):
                groups.append(int(dut.qspi_sio_o.value) & 0xF)
        transactions.append(groups)
    return transactions


async def mapped_write_burst(dut, base, values):
    """Back-to-back sequential word writes, pipelined as a CPU issues them."""
    def address_phase(address):
        dut.HADDR.value = address & 0xFFF
        dut.HMEMADDR.value = address
        dut.HSIZE.value = HSIZE_WORD
        dut.HTRANS.value = HTRANS_NONSEQ
        dut.HWRITE.value = 1
        dut.HSEL.value = 0
        dut.HMEMSEL.value = 1
        dut.HREADYIN.value = 1

    await RisingEdge(dut.HCLK)
    address_phase(base)
    await RisingEdge(dut.HCLK)

    for index, value in enumerate(values):
        dut.HWDATA.value = value
        if index + 1 < len(values):
            address_phase(base + 4 * (index + 1))
        else:
            dut.HTRANS.value = HTRANS_IDLE
            dut.HMEMSEL.value = 0
        await Timer(1, unit="ps")
        while not int(dut.HREADYOUT.value):
            await RisingEdge(dut.HCLK)
            await Timer(1, unit="ps")
        dut.HREADYIN.value = 1
        await RisingEdge(dut.HCLK)


async def record_ce_windows(dut, ce_value, transactions, lengths):
    """Append the quad groups of every CE# window (one list each) to
    transactions, and its length in HCLK cycles to lengths. Runs until killed."""
    while True:
        await wait_ce(dut, ce_value)
        start = get_sim_time(unit="ns")
        groups = []
        while True:
            await First(RisingEdge(dut.qspi_sck_o), ValueChange(dut.qspi_ce_n_o))
            await Timer(1, unit="ps")
            if int(dut.qspi_ce_n_o.value) != ce_value:
                break
            if int(dut.qspi_sck_o.value):
                groups.append(int(dut.qspi_sio_o.value) & 0xF)
        lengths.append(round((get_sim_time(unit="ns") - start) / HCLK_PERIOD_NS))
        transactions.append(groups)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memory_mapped_stream_respects_tcem(dut):
    """A long sequential stream closes CE# before the APS6404L's tCEM limit
    (80 HCLK at 10 MHz) and carries on in a new transaction at the right
    address, with no data lost or repeated."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=0))

    base = 0x002000
    values = [0x1000_0000 * (i + 1) + 0x0102_0304 * i for i in range(12)]
    values = [v & 0xFFFFFFFF for v in values]

    transactions, lengths = [], []
    recorder = cocotb.start_soon(record_ce_windows(dut, 0b10, transactions, lengths))
    await mapped_write_burst(dut, base, values)
    await wait_ce(dut, 0b11)
    await ClockCycles(dut.HCLK, 10)
    recorder.cancel()

    words = []
    for groups in transactions:
        assert len(groups) >= 16 and (len(groups) - 8) % 8 == 0, f"bad transaction length {len(groups)}"
        assert groups_to_int(groups[:2], 4) == 0x02
        assert groups_to_int(groups[2:8], 4) == base + 4 * len(words), "restart at the wrong address"
        for offset in range(8, len(groups), 8):
            words.append(groups_to_int(groups[offset:offset + 8], 4))

    dut._log.info("CE# windows: %s HCLK, %s groups", lengths, [len(t) for t in transactions])
    assert len(transactions) >= 2, "the stream was never split"
    assert any(len(t) > 16 for t in transactions), "nothing was streamed"
    assert max(lengths) <= 80, f"CE# low for {max(lengths)} HCLK, over tCEM"
    assert words == [ahb_word_to_wire(v) for v in values]


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_psram_qpi_only_policy(dut):
    """Review F4: a single-bit PSRAM transfer cannot meet tCEM (8 us), so only
    bare opcodes (0x35 enter QPI, 0x66/0x99 reset) run in single-bit mode."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_IE_ERR)

    # Manual read with an address phase: refused before START, CFG_ERR.
    await write_reg(dut, REG_CMD, make_cmd(0x03, start=True, read=True, addr_en=True, data_en=True))
    status = await read_reg(dut, REG_STATUS)
    assert not (status & STATUS_BUSY)
    assert status & STATUS_CFG_ERR
    assert int(dut.qspi_ce_n_o.value) == 0b11
    await write_reg(dut, REG_STATUS, STATUS_CFG_ERR)

    # A bare opcode still runs.
    monitor = cocotb.start_soon(capture_tx_groups(dut, 8, quad=False, ce_value=0b10))
    await write_reg(dut, REG_CMD, make_cmd(0x66, start=True))
    assert groups_to_int(await monitor, 1) == 0x66
    await wait_status(dut, STATUS_DONE, STATUS_DONE)
    assert not (await read_reg(dut, REG_STATUS) & STATUS_CFG_ERR)

    # Window access to the PSRAM in single-bit mode: AHB ERROR and CFG_ERR,
    # and nothing on the wires.
    value, hresp, saw_wait = await mapped_read(dut, 0x000100)
    assert hresp == 1
    assert value == 0
    assert int(dut.qspi_ce_n_o.value) == 0b11
    assert await read_reg(dut, REG_STATUS) & STATUS_CFG_ERR


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_window_rejects_unsupported_spi_mode(dut):
    """Review F10: the mode 0 / mode 3 check also covers window accesses."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_CPOL | CTRL_QUAD_MODE | CTRL_IE_ERR)  # mode 2
    value, hresp, saw_wait = await mapped_read(dut, 0x000100)
    assert hresp == 1
    assert int(dut.qspi_ce_n_o.value) == 0b11
    assert await read_reg(dut, REG_STATUS) & STATUS_CFG_ERR


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_manual_start_then_window_access(dut):
    """Review F1/F2: a CMD START followed straight away by a window access (a
    CPU store then a PSRAM access) runs the manual command first, then the
    window transfer, and still sets STATUS.DONE for the manual command."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (0 << CTRL_CLKDIV_SHIFT))

    async def capture_two():
        first = await capture_tx_groups(dut, 2, quad=True, ce_value=0b10)
        await wait_ce(dut, 0b11)
        second = await capture_tx_groups(dut, 16, quad=True, ce_value=0b10)
        return first, second

    monitor = cocotb.start_soon(capture_two())

    address, value = 0x000040, 0x1122_3344
    await RisingEdge(dut.HCLK)
    # Address phase: CMD write.
    dut.HSEL.value = 1
    dut.HMEMSEL.value = 0
    dut.HADDR.value = REG_CMD
    dut.HSIZE.value = HSIZE_WORD
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 1
    dut.HREADYIN.value = 1
    await RisingEdge(dut.HCLK)
    # CMD data phase (START, bare 0x66) under the window write's address phase.
    dut.HWDATA.value = make_cmd(0x66, start=True)
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 1
    dut.HADDR.value = address & 0xFFF
    dut.HMEMADDR.value = address
    await RisingEdge(dut.HCLK)
    # Window write data phase.
    dut.HWDATA.value = value
    dut.HTRANS.value = HTRANS_IDLE
    dut.HMEMSEL.value = 0
    dut.HWRITE.value = 0
    await Timer(1, unit="ps")
    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")
    assert int(dut.HRESP.value) == 0
    await RisingEdge(dut.HCLK)

    # Bounded: with F1 the 0x66 never reaches the wires.
    first, second = await with_timeout(monitor, 50, "us")
    assert groups_to_int(first, 4) == 0x66
    assert groups_to_int(second[:2], 4) == 0x02
    assert groups_to_int(second[2:8], 4) == address
    assert groups_to_int(second[8:], 4) == ahb_word_to_wire(value)

    await wait_status(dut, STATUS_DONE, STATUS_DONE)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_psram_tcem_limits(dut):
    """Review F4: every PSRAM command runs at CLKDIV 0, and one with a data
    phase may wait at most PSRAM_MAX_DUMMY (8) cycles. Refused STARTs are OKAY
    plus CFG_ERR and leave CMD unchanged; refused window accesses are AHB
    ERROR plus CFG_ERR. The NOR has no such limit."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    async def refused_start(cmd):
        before = await read_reg(dut, REG_CMD)
        await write_reg(dut, REG_CMD, cmd)
        status = await read_reg(dut, REG_STATUS)
        assert not (status & STATUS_BUSY), f"CMD 0x{cmd:08x} started"
        assert status & STATUS_CFG_ERR, f"CMD 0x{cmd:08x} not refused"
        assert int(dut.qspi_ce_n_o.value) == 0b11
        assert await read_reg(dut, REG_CMD) == before
        await write_reg(dut, REG_STATUS, STATUS_CFG_ERR)

    # CLKDIV 1: even a bare single-bit opcode is refused for the PSRAM ...
    await write_reg(dut, REG_CTRL, 1 << CTRL_CLKDIV_SHIFT)
    await refused_start(make_cmd(0x35, start=True))
    # ... but runs on the NOR.
    monitor = cocotb.start_soon(capture_tx_groups(dut, 8, quad=False, ce_value=0b01))
    await write_reg(dut, REG_CMD, make_cmd(0x66, start=True, target=1))
    assert groups_to_int(await monitor, 1) == 0x66
    await wait_status(dut, STATUS_DONE, STATUS_DONE)
    await write_reg(dut, REG_STATUS, STATUS_DONE)

    # QPI at CLKDIV 1: a PSRAM read is refused, as is a window access.
    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE | (1 << CTRL_CLKDIV_SHIFT))
    await refused_start(make_cmd(0xEB, start=True, read=True, addr_en=True, data_en=True, dummy=6))
    value, hresp, _ = await mapped_read(dut, 0x000040)
    assert hresp == 1 and value == 0
    assert await read_reg(dut, REG_STATUS) & STATUS_CFG_ERR
    await write_reg(dut, REG_STATUS, STATUS_CFG_ERR)

    # QPI at CLKDIV 0: 9 wait cycles is one too many; 8 runs.
    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE)
    await refused_start(make_cmd(0xEB, start=True, read=True, addr_en=True, data_en=True, dummy=9))
    responder = cocotb.start_soon(respond_read(dut, opcode_groups=2, address_groups=6, dummy_cycles=8,
                                               response=0x0BAD_F00D, quad=True, ce_value=0b10))
    await write_reg(dut, REG_CMD, make_cmd(0xEB, start=True, read=True, addr_en=True, data_en=True, dummy=8))
    await responder
    await wait_status(dut, STATUS_DONE | STATUS_RX_VALID, STATUS_DONE | STATUS_RX_VALID)
    assert await read_reg(dut, REG_DATA) == 0x0BAD_F00D
    assert not (await read_reg(dut, REG_STATUS) & STATUS_CFG_ERR)
    await write_reg(dut, REG_STATUS, STATUS_DONE | STATUS_RX_VALID)

    # The window's read wait cycles (MEMCFG.DUMMY) are held to the same limit;
    # a window write has no wait cycles and still runs.
    await write_reg(dut, REG_MEMCFG, make_memcfg(dummy=9))
    value, hresp, _ = await mapped_read(dut, 0x000040)
    assert hresp == 1 and value == 0
    assert await read_reg(dut, REG_STATUS) & STATUS_CFG_ERR
    await write_reg(dut, REG_STATUS, STATUS_CFG_ERR)
    monitor = cocotb.start_soon(capture_tx_groups(dut, 16, quad=True, ce_value=0b10))
    hresp, _ = await mapped_write(dut, 0x000040, 0x1234_5678)
    assert hresp == 0
    assert groups_to_int((await monitor)[:2], 4) == 0x02


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_single_bit_wp_hold_released_with_ce(dut):
    """Review F9: single-bit transfers hold SIO2/SIO3 (WP#/HOLD#) high for the
    whole time CE# is low, in modes 0 and 3, and release them with CE#."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    for ctrl in (1 << CTRL_CLKDIV_SHIFT, CTRL_CPOL | CTRL_CPHA | (1 << CTRL_CLKDIV_SHIFT)):
        await write_reg(dut, REG_CTRL, ctrl)
        await write_reg(dut, REG_CMD, make_cmd(0x9F, start=True, read=True, data_en=True, target=1))
        await wait_ce(dut, 0b01)
        while int(dut.qspi_ce_n_o.value) == 0b01:
            oe = int(dut.qspi_sio_oe.value)
            assert (oe >> 2) == 0b11 and (int(dut.qspi_sio_o.value) >> 2) == 0b11, f"oe=0b{oe:04b}"
            assert oe & 0b0010 == 0, "SIO1 driven in single-bit mode"
            await RisingEdge(dut.HCLK)
            await Timer(1, unit="ps")
        assert int(dut.qspi_sio_oe.value) == 0, "SIO still driven after CE# rose"
        await wait_status(dut, STATUS_DONE, STATUS_DONE)
        await write_reg(dut, REG_STATUS, STATUS_DONE | STATUS_RX_VALID)


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_window_config_independent_of_cmd(dut):
    """Design review: the window takes its target and read wait cycles from
    MEMCFG. A manual NOR command (CMD.TARGET=1, CMD.DUMMY=0) does not move the
    window off the PSRAM or change its wait cycles."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE)
    monitor = cocotb.start_soon(capture_tx_groups(dut, 2, quad=True, ce_value=0b01))
    await write_reg(dut, REG_CMD, make_cmd(0x05, start=True, target=1, dummy=0))
    await monitor
    await wait_status(dut, STATUS_DONE, STATUS_DONE)
    await write_reg(dut, REG_STATUS, STATUS_DONE)

    # MEMCFG still at reset: PSRAM, 6 wait cycles.
    responder = cocotb.start_soon(respond_read(dut, opcode_groups=2, address_groups=6, dummy_cycles=6,
                                               response=0x600D_CAFE, quad=True, ce_value=0b10))
    value, hresp, _ = await mapped_read(dut, 0x000080)
    sent = await responder
    assert hresp == 0
    assert groups_to_int(sent[:2], 4) == 0xEB
    assert value == 0x600D_CAFE


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_memcfg_write_then_window_access(dut):
    """A MEMCFG write followed straight away by a window access (the write's
    data phase under the access's address phase, as a CPU issues them) uses
    the new MEMCFG: the target is taken when the access starts, not in its
    address phase."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    await write_reg(dut, REG_CTRL, CTRL_QUAD_MODE)
    responder = cocotb.start_soon(respond_read(dut, opcode_groups=2, address_groups=6, dummy_cycles=3,
                                               response=0x0F0F_1234, quad=True, ce_value=0b01))
    address = 0x000100

    await RisingEdge(dut.HCLK)
    dut.HSEL.value = 1
    dut.HMEMSEL.value = 0
    dut.HADDR.value = REG_MEMCFG
    dut.HSIZE.value = HSIZE_WORD
    dut.HTRANS.value = HTRANS_NONSEQ
    dut.HWRITE.value = 1
    dut.HREADYIN.value = 1
    await RisingEdge(dut.HCLK)
    # MEMCFG data phase (NOR, 3 wait cycles) under the window read's address phase.
    dut.HWDATA.value = make_memcfg(target=1, dummy=3)
    dut.HSEL.value = 0
    dut.HMEMSEL.value = 1
    dut.HWRITE.value = 0
    dut.HADDR.value = address & 0xFFF
    dut.HMEMADDR.value = address
    await RisingEdge(dut.HCLK)
    dut.HTRANS.value = HTRANS_IDLE
    dut.HMEMSEL.value = 0
    await Timer(1, unit="ps")
    while not int(dut.HREADYOUT.value):
        await RisingEdge(dut.HCLK)
        await Timer(1, unit="ps")
    assert int(dut.HRESP.value) == 0
    assert int(dut.HRDATA.value) == 0x0F0F_1234
    await RisingEdge(dut.HCLK)

    sent = await with_timeout(responder, 20, "us")
    assert groups_to_int(sent[:2], 4) == 0xEB


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def test_init_done_cleared_by_psram_reset(dut):
    """Design review: INIT_DONE follows the PSRAM's mode. 0x35 sets it; Reset
    (0x99) or Exit Quad Mode (0xF5) sends the device back to SPI mode and
    clears it; Reset Enable (0x66) alone does not."""
    cocotb.start_soon(Clock(dut.HCLK, HCLK_PERIOD_NS, unit="ns").start())
    await reset_dut(dut)

    async def run(opcode, ctrl):
        await write_reg(dut, REG_CTRL, ctrl)
        await write_reg(dut, REG_CMD, make_cmd(opcode, start=True))
        status = await wait_status(dut, STATUS_DONE, STATUS_DONE)
        await write_reg(dut, REG_STATUS, STATUS_DONE)
        assert not (status & STATUS_CFG_ERR)
        return bool(status & STATUS_INIT_DONE)

    assert await run(0x35, 0)
    assert await run(0x66, CTRL_QUAD_MODE)
    assert not await run(0x99, CTRL_QUAD_MODE)
    assert await run(0x35, 0)
    assert not await run(0xF5, CTRL_QUAD_MODE)
