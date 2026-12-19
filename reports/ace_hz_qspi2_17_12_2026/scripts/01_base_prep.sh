#!/bin/bash
# Stage 1: collect from the base run what the ECO chain's sign-off resumes from
# (as base/ was made for ace_hz_qspi), and print the max_ss setup worst slack
# to pass to chain_local.sh as BASE_SS_WS.
set -o pipefail
K=$(cd "$(dirname "$0")" && pwd); G=$(cd "$K/../.." && pwd)
R=$G/librelane/classic/runs/ace_hz_qspi2; TOP=grouper_soc_chip_core
pick() { ls -d $1 2>/dev/null | tail -1; }
RRO=$(pick "$R/*-odb-removeroutingobstructions"); DR=$(pick "$R/*-openroad-detailedrouting")
VH=$(pick "$R/*-odb-writeverilogheader"); JH=$(pick "$R/../ace_hz_qspi2_syn/*-yosys-jsonheader")
for d in "$RRO" "$DR" "$VH" "$JH"; do [ -n "$d" ] || { echo "missing a step folder under $R"; exit 1; }; done
mkdir -p $K/base
cp $RRO/state_out.json $DR/$TOP.sdc $VH/$TOP.vh $JH/$TOP.h.json $K/base/ || exit 1
ls -la $K/base
# The timing ECO measures its gain against the routed base's extracted
# max_ss setup worst slack: compute it with the ECO's own rcx_sta.tcl.
source $K/env_hdr.sh
mkdir -p $K/out/base_sta
ECO_IN_ODB=$DR/$TOP.odb ECO_CORNER=max_ss_125C_3v00 ECO_OUT_DIR=$K/out/base_sta/sta $OR $E/rcx_sta.tcl > $K/out/base_sta/rcx_sta.max_ss.log 2>&1 || { tail -20 $K/out/base_sta/rcx_sta.max_ss.log; exit 1; }
grep -E '^ECOSTA' $K/out/base_sta/rcx_sta.max_ss.log
echo "Pass the max_ss setup worst slack above to chain_local.sh as BASE_SS_WS."
