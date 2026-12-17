#!/usr/bin/env bash
#
# FuseSoC pre_build hook: put the ROM image that is in the layout into the
# simulation, instead of rebuilding the bootloader.
#
# sw/boot/boot.hex is the image hardened into final/ (sw/boot/boot.ref,
# V-ROM-CHK-002). Rebuilding it here gives a different image: the pinned GCC
# 14 emits one more instruction than the GCC 16 that built the layout's, and
# simulation builds it at 625000 baud rather than the 19200 compiled into the
# silicon. So by default this publishes the committed image unchanged, with
# rom_baud.txt telling test_soc.py to talk to it at 19200 until the bank
# switch.
#
# The rebuilt_rom target of grouper_soc_directed keeps the old behaviour,
# rebuilding the bootloader from source at FW_BAUD, for work on the
# bootloader itself. It is a separate target, not a switch here, because the
# ROM's size (boot.meta.vh) is fixed when the model is verilated, and make
# checks that file before this hook runs: one work root fed two image sizes
# keeps the first and fails $readmemh on the second.
#
# Run with the Edalize work root as cwd, after the firmware hook (which
# publishes uart_baud.txt, the image's rate).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BOOT_DIR="$REPO_ROOT/sw/boot"


md5() { if command -v md5sum >/dev/null; then md5sum "$1" | cut -d' ' -f1; else md5 -q "$1"; fi; }

want=$(awk '$1 == "layout" { print $2 }' "$BOOT_DIR/boot.ref")
have=$(md5 "$BOOT_DIR/boot.vmem")
if [ "$have" != "$want" ]; then
    echo "ERROR: sw/boot/boot.vmem (md5 $have) is not the layout image ($want)." >&2
    echo "       Restore it (git checkout -- sw/boot), or use the rebuilt_rom target." >&2
    exit 1
fi

cp "$BOOT_DIR/boot.hex" boot.hex
echo "bootloader (layout image, boot.vmem md5 $have)" > fw_id.txt
echo 19200 > rom_baud.txt
echo "publish_layout_rom.sh: published the layout ROM image (19200 baud) to $PWD"
