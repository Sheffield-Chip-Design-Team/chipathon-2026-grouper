"""Cycle-by-cycle capture of a few signals around a trigger, for waveforms.

A full VCD of the SoC is far too big to fetch from a batch job for a handful
of cycles. This samples a fixed list of signals on every falling clock edge
(mid-cycle, after the combinational logic has settled), keeps a short history,
and when the trigger signal is 1 records a window of PRE cycles before and
POST after. Each finished window is logged as one JSON line between markers,
so it can be cut out of the job log:

    WAVE_WINDOW_JSON {"t_ns": ..., "signals": {"name": [v0, v1, ...]}}

A signal that does not exist in this build (RTL before and after a change)
is left out. A value with X or Z bits is recorded as null.
"""

import collections
import json
import logging

import cocotb
import cocotb.utils
from cocotb.triggers import FallingEdge

log = logging.getLogger("cocotb.wave_window")


def _resolve(root, path):
    obj = root
    for part in path.split("."):
        obj = getattr(obj, part)
    return obj


def _value(handle):
    try:
        return int(handle.value)
    except ValueError:
        return None


class WaveWindow:
    def __init__(self, dut, clk, signals, trigger, pre=12, post=40, max_windows=4):
        self.clk = clk
        self.handles = {}
        for name, path in signals:
            try:
                self.handles[name] = _resolve(dut, path)
            except AttributeError:
                log.info("wave_window: no %s in this build", path)
        self.trigger = _resolve(dut, trigger)
        self.pre = pre
        self.post = post
        self.max_windows = max_windows
        self.history = collections.deque(maxlen=pre)

    def start(self):
        cocotb.start_soon(self._run())
        return self

    def _sample(self):
        return {name: _value(h) for name, h in self.handles.items()}

    async def _run(self):
        windows = 0
        while windows < self.max_windows:
            await FallingEdge(self.clk)
            row = self._sample()
            if _value(self.trigger) != 1:
                self.history.append(row)
                continue

            t_ns = cocotb.utils.get_sim_time("ns")
            rows = list(self.history) + [row]
            for _ in range(self.post):
                await FallingEdge(self.clk)
                rows.append(self._sample())
            self.history.clear()

            window = {
                "t_ns": t_ns,
                "trigger_index": len(rows) - self.post - 1,
                "signals": {n: [r[n] for r in rows] for n in self.handles},
            }
            log.info("WAVE_WINDOW_JSON %s", json.dumps(window))
            windows += 1


CPU = "u_grouper_soc_dig_ss.u_cpu_ss"
SPI = "u_grouper_soc_dig_ss.u_periph_ss.u_spi_m"

# Around a bank switch: the CPU's side of the port, the reset sequencing, the
# peripheral bus, and the SPI master's push path.
BANK_SWITCH_SIGNALS = [
    ("cpu.c_htrans", f"{CPU}.c_htrans"),
    ("cpu.c_haddr", f"{CPU}.c_haddr"),
    ("cpu.c_hwrite", f"{CPU}.c_hwrite"),
    ("cpu.c_hready", f"{CPU}.c_hready"),
    ("cpu.c_hwdata", f"{CPU}.c_hwdata"),
    ("cpu.bank_write", f"{CPU}.bank_write"),
    ("cpu.bank_reset_r", f"{CPU}.bank_reset_r"),
    ("cpu.bank_reset_req", f"{CPU}.bank_reset_req"),
    ("cpu.block_r", f"{CPU}.block_r"),
    ("cpu.rst_go_r", f"{CPU}.rst_go_r"),
    ("cpu.rst_n_cpu", f"{CPU}.rst_n_cpu"),
    ("cpu.dph_ext", f"{CPU}.dph_ext"),
    ("bus.HTRANS", f"{CPU}.HTRANS"),
    ("bus.HADDR", f"{CPU}.HADDR"),
    ("bus.HWRITE", f"{CPU}.HWRITE"),
    ("bus.HWDATA", f"{CPU}.HWDATA"),
    ("bus.HREADY", f"{CPU}.HREADY"),
    ("bus.HRESP", f"{CPU}.HRESP"),
    ("spi.HSEL", f"{SPI}.HSEL"),
    ("spi.HREADYOUT", f"{SPI}.HREADYOUT"),
    ("spi.push_stall", f"{SPI}.push_stall"),
    ("spi.tx_push", f"{SPI}.tx_push"),
    ("spi.tx_push_data", f"{SPI}.tx_push_data"),
    ("spi.tx_full", f"{SPI}.tx_full"),
    ("spi.int_overflow", f"{SPI}.int_overflow"),
]


def watch_bank_switches(dut):
    return WaveWindow(dut, dut.clk, BANK_SWITCH_SIGNALS,
                      trigger=f"{CPU}.bank_write").start()
