#!/usr/bin/env bash
REPO=$(cd "$(dirname "$0")/../../.." && pwd)   # repo root
source ~/Documents/EDAs/env.sh >/dev/null 2>&1
export PATH=${EDAS:-$HOME/Documents/EDAs}/tools/librelane-3.1-venv/bin:$PATH PDK_ROOT=$REPO/gf180mcu PYTHONPATH=$REPO/build/pnr-ace_hz/pylib
cd $REPO/librelane/classic
librelane-3.1 config_ace_hz.yaml --pdk gf180mcuD --pdk-root $PDK_ROOT --manual-pdk --scl gf180mcu_fd_sc_mcu7t5v0 --with-initial-state $REPO/build/eco_final/state_in.json --from OpenROAD.CheckAntennas-1 --run-tag ace_hz_eco_final --overwrite
