#!/bin/bash
# Stage 0: synthesis + full PnR of work/qspi-tapeout with config_ace_hz.yaml,
# tag ace_hz_em, through librelane/classic/pnr_slim.sh (ICG TE tie, CTS
# patch, ACE PDN bridges). Runs locally, as ace_hz_qspi did.
#   bash 00_base.sh            # full flow
#   SYNTH_ONLY=1 bash 00_base.sh
set -o pipefail
K=$(cd "$(dirname "$0")" && pwd); G=$(cd "$K/../.." && pwd)
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
export PATH=$HOME/Documents/EDAs/tools/librelane-3.1-venv/bin:$PATH CROSS=riscv-none-elf-
export PDK_ROOT=/Users/el1mre/Documents/Grouper/gf180mcu
cd "$G" || exit 1
[ -z "$(git status --porcelain --untracked-files=no -- hw sw/boot librelane)" ] || { echo "uncommitted changes under hw/, sw/boot or librelane/: commit first"; git status --short -- hw sw/boot librelane; exit 1; }
echo "commit $(git rev-parse --short HEAD) $(git log -1 --format=%s)"
echo "librelane $(python3 -c 'import librelane;print(librelane.__version__)')"
bash librelane/classic/pnr_slim.sh config_ace_hz.yaml ace_hz_em
