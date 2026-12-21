#!/bin/bash
# Re-harden rh1: synthesis + full PnR with config_ace_hz_rh1.yaml (post-GRT repair margins 25 %),
# on the latest EDAs tools and the organisers' PDK (wafer.space template pins open_pdks gf180mcuD 354ca965):
#   LibreLane 3.1.0rc2 through EDAs' librelane-3.1 wrapper (Yosys 0.72, magic, netgen, KLayout from EDAs),
#   OpenROAD lln-26.4.post5 + LibreLane's patched OpenSTA (EDA_OPENROAD_ENV=nix/openroad-26q4-ll-env),
#   PDK_ROOT=EDAs/pdks (gf180mcuD -> ciel 354ca965).
set -o pipefail
SD=$(cd "$(dirname "$0")" && pwd); G=$(cd "$SD/../../.." && pwd); EDAS=${EDAS:-$HOME/Documents/EDAs}; E=$EDAS   # E is the tool root in this script only
source $E/env.sh >/dev/null 2>&1
export PATH=$E/tools/librelane-3.1-venv/bin:$PATH CROSS=riscv-none-elf-
export EDA_OPENROAD_ENV=$E/nix/openroad-26q4-ll-env LL=$E/bin/librelane-3.1
export PDK_ROOT=$E/pdks
echo "openroad $($EDA_OPENROAD_ENV/bin/openroad -version 2>&1 | head -1), sta $(readlink -f $EDA_OPENROAD_ENV/bin/sta | cut -d/ -f4)"
echo "librelane $(python3 -c 'import librelane;print(librelane.__version__)'), pyosys $(python3 -c 'import importlib.metadata as m;print(m.version("pyosys"))')"
echo "PDK $(head -1 $PDK_ROOT/gf180mcuD/SOURCES) ($(readlink $PDK_ROOT/gf180mcuD))"
cd $G || exit 1
echo "commit $(git rev-parse --short HEAD); config diff vs config_ace_hz.yaml: $(diff librelane/classic/config_ace_hz.yaml librelane/classic/$CFG | grep -c '^>') added lines"
date
DPL_DIAMOND=1 bash librelane/classic/pnr_slim.sh $CFG $TAG
rc=$?; date; git checkout -- sw/boot 2>/dev/null; exit $rc
