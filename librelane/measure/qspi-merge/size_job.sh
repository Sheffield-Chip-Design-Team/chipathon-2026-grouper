#!/bin/bash
# Synthesise ahb_qspi (+qspi) and interconnect_ss from hz/ace-8k (old) and
# work/qspi-merge (new) to the gf180 7-track library and report area/flops.
set -u
export PATH=/foss/tools/bin:$PATH
D=/foss/designs
LIB=$(ls ${PDK_ROOT:-/foss/pdks}/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/*tt*025C*5v00*.lib 2>/dev/null | head -1)
[ -z "$LIB" ] && LIB=$(find / -name 'gf180mcu_fd_sc_mcu7t5v0__tt*.lib' 2>/dev/null | head -1)
echo "LIB=$LIB"
W=/foss/runs/size-${JOB_ID:-manual}; mkdir -p $W
for v in old new; do for top in ahb_qspi interconnect_ss; do
  files="$D/$v/qspi.sv $D/$v/ahb_qspi.sv"; [ $top = interconnect_ss ] && files="$D/$v/interconnect_ss.sv"
  yosys -q -m slang -l $W/$v-$top.log -p "read_slang $files --top $top; hierarchy -top $top; synth -top $top -flatten; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean; tee -o $W/$v-$top.stat stat -liberty $LIB" >/dev/null 2>&1 \
   || yosys -q -l $W/$v-$top.log -p "read_verilog -sv $files; hierarchy -top $top; synth -top $top -flatten; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean; tee -o $W/$v-$top.stat stat -liberty $LIB" >/dev/null 2>&1
  area=$(grep -m1 -E 'Chip area' $W/$v-$top.stat | awk '{print $NF}')
  cells=$(grep -m1 -E '^\s+[0-9]+ +cells$|Number of cells' $W/$v-$top.stat | grep -oE '[0-9]+' | head -1)
  ff=$(grep -E 'gf180mcu_fd_sc_mcu7t5v0__(dff|sdff|latq)' $W/$v-$top.stat | awk '{s+=$1} END{print s+0}')
  echo "RESULT $v $top area_um2=$area cells=$cells flops=$ff"
done; done
tail -5 $W/new-ahb_qspi.log
