#!/bin/bash
# hw/pd/lec/run_lec.sh as a cluster job. SRC: RTL tree, V: dir with final/nl,
# SYN: the layout run's 06-yosys-synthesis directory (config.json and .nl.v).
set -uo pipefail
export PATH=$PATH:/foss/tools/bin PDK_ROOT=/foss/pdks
export SLANG_PLUGIN=$(find /foss/tools -name slang.so 2>/dev/null | head -1) YOSYS_ABC=$(command -v yosys-abc)
W=/foss/runs/lec; mkdir -p $W/grouper $W/syn; cp -a $SRC/. $W/grouper/; mkdir -p $W/grouper/final; cp -rL $V/final/nl $W/grouper/final/
# the config holds the layout job's own paths
cp $SYN/*.nl.v $W/syn/; sed "s#/foss/runs/pnr-slim-[0-9]*/grouper#$W/grouper#g" $SYN/config.json > $W/syn/config.json
SYN_DIR=$W/syn bash $W/grouper/hw/pd/lec/run_lec.sh $W/grouper $W/out; rc=$?; echo "lec exit $rc"; exit $rc
