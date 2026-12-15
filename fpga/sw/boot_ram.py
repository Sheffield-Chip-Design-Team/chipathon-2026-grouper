#!/usr/bin/env python3
"""Start the RAM image preloaded into the bitstream: wait for the boot ROM's
"hi", send 'B' (swap banks, boot from RAM), then show what the image prints.

    python fpga/sw/boot_ram.py --port COM5          # Windows
    python fpga/sw/boot_ram.py --port /dev/ttyUSB1  # Linux

Press the red CPU_RESET button after starting this if the board is already
past its "hi". Ctrl-C to quit. (Or set SW15 up and the FPGA sends 'B' itself.)
"""

import argparse
import sys
import time

import serial  # pyserial


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", required=True)
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--no-wait", action="store_true", help="send 'B' at once, without waiting for 'hi'")
    a = ap.parse_args()

    with serial.Serial(a.port, a.baud, timeout=0.1) as s:
        if not a.no_wait:
            print("waiting for the boot ROM's 'hi' (press CPU_RESET)...")
            seen = b""
            while b"hi" not in seen:
                seen = (seen + s.read(64))[-8:]
        s.write(b"B")
        print("sent 'B'")
        try:
            while True:
                data = s.read(256)
                if data:
                    sys.stdout.write(data.decode(errors="replace"))
                    sys.stdout.flush()
                else:
                    time.sleep(0.01)
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
