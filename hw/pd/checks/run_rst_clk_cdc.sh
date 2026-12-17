#!/bin/bash
# Clock/reset source trace and clk<->jtag_tck crossing check on a netlist.
# Usage: hw/pd/checks/run_rst_clk_cdc.sh [netlist]   (default final/nl)
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
NL=${1:-$D/../../../final/nl/grouper_soc_chip_core.nl.v}
python3 "$D/trace_rst_clk.py" "$NL"
python3 "$D/cdc.py" "$NL"
