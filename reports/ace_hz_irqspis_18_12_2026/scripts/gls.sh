#!/bin/bash
# Zero-delay gate-level simulation of a sign-off netlist, flops powered up
# random. SRC, V (dir with final/nl), then FW="a,b" or JTAG=1 or neither (boot).
export PATH=$PATH:/foss/tools/riscv-gnu-toolchain/bin:/foss/tools/bin
NL=$V/final/nl/grouper_soc_chip_core.nl.v; echo "netlist $(md5sum < $NL) ${FW:-}${JTAG:+jtag}"
if [ -z "${JTAG:-}" ]; then NETLIST=$NL RUN=$V FLOP_INIT=random exec bash $SRC/hw/pd/gl/gls_job.sh; fi
W=/foss/runs/gls; mkdir -p $W; cp -a $SRC $W/grouper; cd $W/grouper; export PDK_ROOT=/foss/pdks PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0 PYTHONPATH=$PWD
python3 hw/tb/top/run_chip_core_gl.py --netlist $NL --build-dir $W/gl --flop-init random --jtag
