#!/bin/bash
# gls_job.sh - SGE job: macro-level GLS of a finished PnR run. Zero delay by
# default; set SDF=<file> for a delay sim. FLOP_INIT picks the flop power-up
# values to run (default 0,1,random). Set FW=uart_echo,spi_m,... to run sw/tests
# firmware instead of the boot tests. Exits non-zero if any test fails.
#
#   RUN=/foss/runs/pnr-post-9541/grouper/librelane/classic/runs/post_ar \
#   SRC=/foss/designs/grouper-sim/grouper  hqsub ... hw/pd/gl/gls_job.sh
#
# RUN  a LibreLane run dir (must hold final/nl/*.nl.v, or pass NETLIST=)
# SRC  repo snapshot to test (read-only NFS; copied to /foss/runs)
set -uo pipefail
. "$(dirname "$0")/../pdk.sh" || exit 1   # open_pdks gf180mcuD 354ca965 (falls back to /foss/pdks if that is it)
SRC=${SRC:-/foss/designs/grouper-sim/grouper}
WORK=/foss/runs/gls-${JOB_ID:-manual}; rm -rf "$WORK"; mkdir -p "$WORK"
cp -a "$SRC/." "$WORK/grouper/" || exit 1
cd "$WORK/grouper" || exit 1

NETLIST=${NETLIST:-$RUN/final/nl/grouper_soc_chip_core.nl.v}
[ -s "$NETLIST" ] || { echo "FATAL: no netlist at $NETLIST (run not finished?)"; exit 1; }
grep -q uart_tx_PDRV0 "$NETLIST" || { echo "FATAL: netlist lacks the pad-control ports - stale run"; exit 1; }

# Bring up the Python env used by the SIM CI (cocotb + the repo's tb deps).
command -v iverilog >/dev/null || { echo "FATAL: iverilog not in this image"; exit 1; }
python3 -c "import cocotb; print('cocotb', cocotb.__version__)" || { echo "FATAL: cocotb missing"; exit 1; }

export PYTHONPATH=$PWD
python3 hw/tb/top/run_chip_core_gl.py --netlist "$NETLIST" --build-dir "$WORK/gl" \
    --flop-init "${FLOP_INIT:-0,1,random}" ${SDF:+--sdf "$SDF"} ${FW:+--fw "$FW"} \
    ${TESTCASE:+--testcase "$TESTCASE"}
rc=$?
echo "===== gls exit code: $rc ====="
exit $rc
