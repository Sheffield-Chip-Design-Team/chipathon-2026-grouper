#!/bin/bash
# Reprogram the Arty (clean reset), load a RAM-linked image over the UART
# bootloader, boot it, and print what the board says for a few seconds.
#   usage: fpga/scripts/run_fw.sh sw/build/firmware.bin [seconds]
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
IMG="$1"; SECS="${2:-8}"; PORT="${PORT:-$(ls /dev/serial/by-id/usb-Digilent_*-if01-port0)}"
source /tools/Xilinx/2025.2/Vivado/settings64.sh >/dev/null 2>&1
(cd "$ROOT/fpga/out" && vivado -mode batch -source ../program.tcl -log prog.log -journal prog.jou \
    -tclargs arty_grouper.bit >/dev/null 2>&1)
pkill hw_server || true; sleep 3
python3 "$ROOT/sw/scripts/load_fw.py" --port "$PORT" --no-boot --quiet "$IMG"
python3 - "$PORT" "$SECS" <<'PY'
import serial, sys, time
s = serial.Serial(sys.argv[1], 19200, timeout=0.5); s.reset_input_buffer(); s.write(b'B'); s.flush()
end = time.time() + float(sys.argv[2]); o = b''
while time.time() < end: o += s.read(256)
sys.stdout.write(o.decode(errors='replace'))
PY
