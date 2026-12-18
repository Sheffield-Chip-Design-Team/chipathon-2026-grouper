#!/usr/bin/env bash
#
# Build the FPGA firmware: the boot ROM (fpga/boot/) and the demo RAM image
# (fpga/demo/), for the Nexys 4 DDR build's 40 MHz clock and 115200 baud.
#
# The repo's sw/ is never modified. It is copied to fpga/build/tree/, the copy's
# sw/src/config.h gets SYS_CLK_HZ = 40 MHz, and the copy's own build scripts
# run there. The silicon ROM image in sw/boot/ stays as it is.
#
# Usage: fpga/sw/build_fpga_sw.sh [--test NAME ...]
#   --test NAME   also build sw/tests/NAME as a RAM image into fpga/demo/NAME.bin
#                 (repeatable), e.g. --test fibonnaci --test stdlib_str
#
# Needs a bare-metal RISC-V GCC supporting rv32emc/ilp32e on PATH
# (CROSS=riscv64-unknown-elf- by default, as for sw/scripts/build_fw.sh).
set -euo pipefail

CLK_HZ=40000000
BAUD=115200

FPGA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_ROOT="$(cd "$FPGA_DIR/.." && pwd)"
TREE="$FPGA_DIR/build/tree"

TESTS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --test) TESTS+=("$2"); shift ;;
        -h|--help) sed -n '3,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
    shift
done

rm -rf "$TREE"
mkdir -p "$TREE"
cp -a "$REPO_ROOT/sw" "$TREE/sw"
rm -rf "$TREE/sw/build"
cp "$REPO_ROOT/grouper_soc.core" "$TREE/"        # build_fw.sh checks it is in a repo root

sed -i -E "s/^#define SYS_CLK_HZ +[0-9]+/#define SYS_CLK_HZ  $CLK_HZ/" "$TREE/sw/src/config.h"
grep -q "^#define SYS_CLK_HZ  $CLK_HZ\$" "$TREE/sw/src/config.h" \
    || { echo "ERROR: could not set SYS_CLK_HZ in the copied config.h" >&2; exit 1; }

cd "$TREE"
echo "=== boot ROM: $CLK_HZ Hz, $BAUD baud"
./sw/scripts/build_bootloader.sh --baud "$BAUD" --no-disasm
mkdir -p "$FPGA_DIR/boot"
cp sw/boot/boot.hex sw/boot/boot.vmem sw/boot/boot.meta.vh "$FPGA_DIR/boot/"

build_ram_image() {   # source.c  output-name
    ./sw/scripts/build_fw.sh --test "$1" --link ram --baud "$BAUD" --no-disasm
    mkdir -p "$FPGA_DIR/demo"
    cp sw/build/firmware.bin "$FPGA_DIR/demo/$2.bin"
    python3 "$FPGA_DIR/sw/bin2mem.py" "$FPGA_DIR/demo/$2.bin" "$FPGA_DIR/demo/$2.mem"
    grep -E ' _(ebss|estack) = ' sw/build/firmware.map || true      # the stack is what lies between
    echo "    $2: $(wc -c < "$FPGA_DIR/demo/$2.bin") bytes"
}

echo "=== demo"
build_ram_image "$FPGA_DIR/sw/fpga_demo.c" fpga_demo
echo "=== raycaster"
cp "$FPGA_DIR/sw/irq_min.c" sw/src/irq/irq.c          # in the copy only; see irq_min.c
build_ram_image "$FPGA_DIR/sw/flash_writer.c" flash_writer
build_ram_image "$FPGA_DIR/sw/raycaster.c" raycaster
cp "$REPO_ROOT/sw/src/irq/irq.c" sw/src/irq/irq.c
for t in "${TESTS[@]}"; do
    echo "=== test $t"
    build_ram_image "$t" "$t"
done

echo "$BAUD" > "$FPGA_DIR/boot/uart_baud.txt"
echo "=== done: fpga/boot/ and fpga/demo/ updated (md5 boot.vmem $(md5sum "$FPGA_DIR/boot/boot.vmem" | cut -c1-8))"
