#!/bin/sh
# Build smoke.bin in the current directory (the simulation work root).
# CROSS selects the toolchain prefix.
set -e
src=$(cd "$(dirname "$0")" && pwd)
CROSS=${CROSS:-riscv64-unknown-elf-}
${CROSS}gcc -march=rv32emc_zicsr -mabi=ilp32e -x assembler-with-cpp -nostdlib \
    -Wl,-Ttext=0 -Wl,--build-id=none -Wl,--no-relax -o smoke.elf "$src/smoke.S"
${CROSS}objcopy -O binary smoke.elf smoke.bin
