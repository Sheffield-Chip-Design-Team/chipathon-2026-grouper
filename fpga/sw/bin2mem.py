#!/usr/bin/env python3
"""Turn a RAM-linked firmware .bin into an updatemem .mem file.

    python fpga/sw/bin2mem.py fpga/demo/fpga_demo.bin fpga/demo/fpga_demo.mem

The image is padded to the full 8 KiB, so preloading also clears whatever a
previous image left in RAM. See fpga_mem.py for the layout.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import fpga_mem  # noqa: E402


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    fpga_mem.write_mem(fpga_mem.load_image(sys.argv[1]), sys.argv[2])


if __name__ == "__main__":
    main()
