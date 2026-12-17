"""OpenOCD remote_bitbang server for a cocotb testbench.

OpenOCD's remote_bitbang driver sends one ASCII byte per JTAG action over TCP:
'0'-'7' set TCK/TMS/TDI (bits 2/1/0), 'R' asks for TDO ('0'/'1' back), 'r'-'u'
set TRST/SRST, 'B'/'b' blink, 'Q' quit. A thread accepts the connection and
queues the bytes; a cocotb coroutine applies them to the DUT pins, holding each
pin state for half_ns of simulated time so the DTM sees real edges.
"""
import queue
import socket
import threading

import cocotb
from cocotb.triggers import Timer


class RemoteBitbang:
    def __init__(self, dut, port=0, half_ns=500):
        self.dut = dut
        self.half_ns = half_ns
        self.rx = queue.Queue()
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind(("127.0.0.1", port))
        self.sock.listen(1)
        self.port = self.sock.getsockname()[1]
        self.conn = None
        self.done = False
        threading.Thread(target=self._serve, daemon=True).start()

    def _serve(self):
        self.conn, _ = self.sock.accept()
        self.conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        while True:
            data = self.conn.recv(4096)
            if not data:
                break
            for b in data:
                self.rx.put(b)
        self.rx.put(ord("Q"))

    async def run(self, until=None):
        """Apply queued commands until OpenOCD quits or disconnects, or until
        `until()` is true while nothing is queued (pass the OpenOCD process's
        poll, so an OpenOCD that exits before connecting cannot hang the test)."""
        dut = self.dut
        idle_ns = self.half_ns
        while True:
            try:
                c = self.rx.get_nowait()
            except queue.Empty:
                if until is not None and until():
                    self.done = True
                    return
                await Timer(idle_ns, unit="ns")       # let simulated time pass while OpenOCD thinks
                continue
            ch = chr(c)
            if "0" <= ch <= "7":
                v = c - ord("0")
                dut.jtag_tdi.value = v & 1
                dut.jtag_tms.value = (v >> 1) & 1
                dut.jtag_tck.value = (v >> 2) & 1
                await Timer(self.half_ns, unit="ns")
            elif ch == "R":
                self.conn.sendall(b"1" if int(dut.jtag_tdo.value) else b"0")
            elif ch == "Q":
                self.done = True
                return
            # r s t u (TRST/SRST), B b (LED): not wired in this SoC
