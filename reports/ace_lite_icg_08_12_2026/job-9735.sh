#!/bin/bash
# dev lite (4 KiB) in the ACE slot: config_ace_lite.yaml via pnr_slim.sh (+ PDN bridges)
export PATH=$PATH:/foss/tools/riscv-gnu-toolchain/bin:/foss/tools/bin
export SRC=/foss/designs/grouper LL=/foss/tools/bin/librelane
grep -q "project_defs/ACE/A12_ACE.def" $SRC/librelane/classic/config_ace_lite.yaml && grep -q "^- GF180_ICG" $SRC/librelane/classic/config_ace_lite.yaml && grep -q GF180_ICG $SRC/hw/rtl/common/clk_gate.sv || { echo "guard: stale tree"; exit 1; }
bash $SRC/librelane/classic/pnr_slim.sh config_ace_lite.yaml ace_lite
rc=$?
ln -sfn /foss/runs/pnr-slim-${JOB_ID}/grouper/librelane/classic/runs/ace_lite /foss/runs/run
exit $rc
