#!/bin/bash
# Collect from a routed run what chain.sh and signoff_eco.sh start from.
#   base_prep.sh <run dir on the NAS> <synthesis run dir> <out dir>
set -euo pipefail
R=$1; SYN=$2; B=$3; TOP=grouper_soc_chip_core; mkdir -p $B
pick() { ls -d $1 | tail -1; }
DR=$(pick "$R/*-openroad-detailedrouting"); RRO=$(pick "$R/*-odb-removeroutingobstructions")
cp -L $RRO/state_out.json $DR/$TOP.{odb,sdc} $B/
cp -L $(ls $DR/$TOP.drc $DR/*.drc 2>/dev/null | head -1) $B/$TOP.drc
cp -L $(python3 - $RRO/state_out.json $R <<'P'
import json,sys,re
p=json.load(open(sys.argv[1]))["vh"]; print(re.sub(r"^/foss/designs/","/srv/eda/designs/james/irqspis/",p))
P
) $B/$TOP.vh
cp -L $SYN/*-yosys-jsonheader/$TOP.h.json $B/
ls -la $B; echo "route DRC: $(grep -c 'violation type' $B/$TOP.drc)"
