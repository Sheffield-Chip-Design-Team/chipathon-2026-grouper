#!/bin/bash
# Structural check: no combinational path from HWDATA to HREADYOUT or HRESP in
# the SPI master, SPI slave or QSPI (Tim's timing review, 17 Dec 2026: such a path runs
# from the CPU through its own write data back into its HREADY).
#
#   hw/formal/hready_cone.sh          # exit 0 if both are clean
#
# Elaborates each block with yosys-slang, flattens it, and walks the input
# cone of HREADYOUT and HRESP backwards, stopping at every flip-flop and
# latch. Any HWDATA bit in that cone fails the check.
set -uo pipefail
cd "$(dirname "$0")/../rtl"
YOSYS=${YOSYS:-$(command -v yosys-ocs || echo yosys)}   # needs the yosys-slang plugin
SLANG=${SLANG_PLUGIN:-slang}
C=common
SPIM="ahb3lite/ahb3lite_pkg.sv $C/small_sync_fifo.sv $C/shift_reg.sv $C/downcounter.sv $C/clk_div.sv $C/clk_div_prog.sv $C/clk_gate.sv $C/clk_out.sv $C/sync.sv $C/pulse_sync.sv spi_m/spi_m_tx.sv spi_m/spi_m_rx.sv spi_m/spi_m_core.sv spi_m/ahb_spi_m.sv"
QSPI="ahb3lite/ahb3lite_pkg.sv $C/sync.sv $C/pulse_sync.sv $C/clk_div.sv $C/clk_gate.sv $C/clk_out.sv qspi/qspi.sv qspi/ahb_qspi.sv"
SPIS="ahb3lite/ahb3lite_pkg.sv spi_s/ahb_spi_s_regs.sv"
GPIO="ahb3lite/ahb3lite_pkg.sv gpio/ahb_gpio_ctrl.sv"
rc=0
check() {   # top, files
  local out
  out=$("$YOSYS" -m "$SLANG" -p "read_slang $2 --top $1; hierarchy -top $1; proc; flatten; opt_clean;
    select -set cone o:HREADYOUT o:HRESP %ci*:-\$dff,\$adff,\$dffe,\$adffe,\$sdff,\$sdffe,\$sdffce,\$aldff,\$aldffe,\$dffsr,\$dffsre,\$dlatch,\$adlatch,\$dlatchsr,\$ff;
    tee -o /dev/stdout select -count @cone;
    tee -o /dev/stdout select -count @cone i:HWDATA %i" 2>&1) || { echo "$1: yosys failed"; echo "$out" | tail -5; rc=2; return; }
  local n w
  n=$(echo "$out" | grep -oE '[0-9]+ objects' | head -1 | grep -oE '[0-9]+')
  w=$(echo "$out" | grep -oE '[0-9]+ objects' | tail -1 | grep -oE '[0-9]+')
  if [ -z "$n" ] || [ "$n" -lt 3 ]; then echo "$1: cone not found ($n objects)"; rc=2
  elif [ "$w" -ne 0 ]; then echo "$1: FAIL, HWDATA is in the HREADYOUT/HRESP cone ($n objects)"; rc=1
  else echo "$1: ok, HWDATA not in the HREADYOUT/HRESP cone ($n objects)"; fi
}
check ahb_spi_m "$SPIM"
check ahb_qspi "$QSPI"
check ahb_spi_s_regs "$SPIS"
check ahb_gpio_ctrl "$GPIO"
exit $rc
