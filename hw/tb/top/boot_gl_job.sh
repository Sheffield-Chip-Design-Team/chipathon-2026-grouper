#!/bin/bash
# boot_gl_job.sh - SGE job: the RTL twin of the firmware GLS (fusesoc target
# boot_gl: 19200 ROM bootloader, image at FW_BAUD, scored by
# test_chip_core_gl_fw). About 20 min, versus hours for the gate-level run.
#
#   FW_TEST=gpio_regs hqsub --name rtl-baud ... hw/tb/top/boot_gl_job.sh
#   hqlog -f <job_id>                      # follow the sim as it runs
#
# The sim's output goes to stdout (the job's .o log) as well as sim.log, so
# hqlog -f shows it live; a summary of the UART/bank-switch lines follows at
# the end. Exits with the sim's exit code.
#
# FW_TEST  sw/tests image to load (default gpio_regs)
# FW_BAUD  the image's UART rate (default 625000)
# SRC      repo snapshot to test (read-only NFS; copied to /foss/runs)
set -uo pipefail
SRC=${SRC:-/foss/designs/grouper}
W=/foss/runs/rtlbaud-${JOB_ID:-manual}; rm -rf "$W"; mkdir -p "$W"
cp -a "$SRC" "$W/grouper" || exit 1
cd "$W/grouper" || exit 1
export PATH=$PATH:/foss/tools/riscv-gnu-toolchain/bin

# Private venv seeded from the shared one; rewrite console-script shebangs.
unset PYTHONPATH
python3 -m venv .env && source .env/bin/activate || exit 1
cp -a /foss/designs/prevenv/lib/python3.12/site-packages/. .env/lib/python3.12/site-packages/
for f in /foss/designs/prevenv/bin/*; do
  n=.env/bin/$(basename "$f"); [ -e "$n" ] && continue
  sed "1s|^#!.*/bin/python.*|#!$PWD/.env/bin/python|" "$f" > "$n" && chmod +x "$n"
done
fusesoc library add grouper_soc . >/dev/null 2>&1
export PYTHONPATH=$PWD
sed -i 's/\r$//' hw/tb/top/grouper_soc_directed.core

export FW_TEST=${FW_TEST:-gpio_regs} FW_BAUD=${FW_BAUD:-625000}
echo "===== boot_gl: FW_TEST=$FW_TEST FW_BAUD=$FW_BAUD, log also at $W/sim.log ====="
timeout 3000 fusesoc run --no-export --target=boot_gl \
    sharc:soc_ip:grouper_soc_directed 2>&1 | tee "$W/sim.log"
rc=${PIPESTATUS[0]}

echo "===== summary ====="
grep -aE 'bank switch|TB baud|uart_tx byte|framing|Grouper \[UART\]|TEST_RESULT|TESTS=|%Error|FAIL' \
    "$W/sim.log" | head -200
echo "===== boot_gl exit code: $rc ====="
exit $rc
