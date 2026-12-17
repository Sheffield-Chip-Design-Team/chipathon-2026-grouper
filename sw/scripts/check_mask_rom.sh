#!/usr/bin/env bash
# Fail if sw/boot/boot.{hex,vmem,meta.vh} are not the image in the signed-off layout.
#
# build_bootloader.sh rewrites these files on every FuseSoC run that has a
# build_bootloader* hook: simulation needs the image it just built, including
# boot.meta.vh (rom_ss's MEM_WORDS), which rom_ss reads from sw/boot. A sim
# build (any baud, any GCC other than the cluster's 16.1.0) is not the mask
# ROM, so after a run restore it with `git checkout -- sw/boot`.
# sw/boot/mask_rom.sha256 records the ace_hz_hzfix_signoff ROM (boot.vmem md5
# 5c4d4f24..., 71 words); update it only when the layout's ROM changes.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../boot"
if shasum -a 256 -c --quiet mask_rom.sha256; then
    echo "sw/boot matches the mask ROM"
else
    echo "ERROR: sw/boot differs from the mask ROM. If a simulation rebuilt it: git checkout -- sw/boot" >&2
    exit 1
fi
