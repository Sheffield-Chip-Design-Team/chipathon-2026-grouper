#!/bin/bash
source "$(dirname "$0")/env_hdr.sh"
RISK_LIBS="${SC}__ss_125C_3v00.lib ${SRAM}__ss_125C_3v00.lib" ODB=${IN:?} SDCF=$ECO_SDC SPEF=${SPEFF:?} OUTF=${OUTF:?} $OR $SD/risk.tcl > $OUTF.log 2>&1; tail -2 $OUTF.log; wc -l < $OUTF
