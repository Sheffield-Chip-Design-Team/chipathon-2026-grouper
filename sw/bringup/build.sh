#!/bin/sh
# Build sw/bringup/build/first_light.{elf,bin,lst}. CROSS selects the toolchain prefix.
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-$here/build}; mkdir -p "$out"
CROSS=${CROSS:-riscv64-unknown-elf-}
${CROSS}gcc -march=rv32emc_zicsr -mabi=ilp32e -x assembler-with-cpp -nostdlib \
    -Wl,-Ttext=0 -Wl,--build-id=none -Wl,--no-relax -o "$out/first_light.elf" "$here/first_light.S"
${CROSS}objcopy -O binary "$out/first_light.elf" "$out/first_light.bin"
${CROSS}objdump -d "$out/first_light.elf" > "$out/first_light.lst"
