#!/bin/bash
# Zero-delay GLS boot tests, flops powered up random, on the ti-hzfix ECO sign-off netlist (job 10441)
export PATH=$PATH:/foss/tools/riscv-gnu-toolchain/bin:/foss/tools/bin SRC=/foss/designs/grouper
export NETLIST=/foss/designs/hzfix_nl/grouper_soc_chip_core.nl.v RUN=/foss/designs/hzfix_nl FLOP_INIT=random
bash $SRC/hw/pd/gl/gls_job.sh
