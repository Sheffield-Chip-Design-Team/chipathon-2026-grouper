#!/usr/bin/env bash
# V-ROM-CHK-002: check that the committed boot ROM image is the layout's and
# that the bootloader source still builds to the recorded reference image.
# Needs the pinned RISC-V GCC (CROSS) and leaves sw/boot as it found it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REF="$ROOT/sw/boot/boot.ref"
want_layout=$(awk '$1=="layout"{print $2}' "$REF")
want_gcc14=$(awk '$1=="gcc14"{print $2}' "$REF")
md5f() { if command -v md5sum >/dev/null; then md5sum "$1" | cut -d' ' -f1; else md5 -q "$1"; fi; }

rc=0
have=$(md5f "$ROOT/sw/boot/boot.vmem")
if [ "$have" != "$want_layout" ]; then
    echo "FAIL: sw/boot/boot.vmem is $have, not the layout image $want_layout" >&2; rc=1
else
    echo "ok: committed boot.vmem is the layout image ($have)"
fi

save=$(mktemp -d)
cp -p "$ROOT"/sw/boot/boot.{hex,vmem,meta.vh} "$save/"
trap 'cp -p "$save"/boot.{hex,vmem,meta.vh} "$ROOT/sw/boot/"; rm -rf "$save"' EXIT
"$ROOT/sw/scripts/build_bootloader.sh" --no-disasm > "$save/build.log" 2>&1 || {
    cat "$save/build.log" >&2; echo "FAIL: build_bootloader.sh" >&2; exit 1; }
"${CROSS:-riscv64-unknown-elf-}gcc" --version | head -1
built=$(md5f "$ROOT/sw/boot/boot.vmem")
if [ "$built" != "$want_gcc14" ]; then
    echo "FAIL: the bootloader source now builds to $built, not $want_gcc14." >&2
    echo "      The source changed since the layout ROM was made, or the toolchain is not" >&2
    echo "      the pinned one. See sw/boot/boot.ref." >&2
    rc=1
else
    echo "ok: source rebuilds to the recorded reference ($built)"
fi
exit $rc
