#!/bin/bash
# Slew/cap violators of the ti-hzfix sign-off netlist against the cell libraries' own limits (no design-wide limits)
export PATH=$PATH:/foss/tools/bin
P=/foss/pdks/gf180mcuD; SCL=gf180mcu_fd_sc_mcu7t5v0; V=/foss/designs/hzfix_views/final; TOP=grouper_soc_chip_core
SRAM=/foss/designs/grouper/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
W=/foss/runs/drvlib; mkdir -p $W; grep -vE 'set_max_(transition|capacitance|fanout)' $V/sdc/$TOP.sdc > $W/nolimit.sdc
for c in max_ss_125C_3v00:ss_125C_3v00:max nom_tt_025C_3v30:tt_025C_3v30:nom min_ff_n40C_3v60:ff_n40C_3v60:min; do
IFS=: read corner lc rc <<< "$c"
cat > $W/$corner.tcl <<T
read_liberty $P/libs.ref/$SCL/lib/${SCL}__$lc.lib
read_liberty ${SRAM}__$lc.lib
read_verilog $V/nl/$TOP.nl.v
link_design $TOP
read_spef $V/spef/$rc/$TOP.$rc.spef
read_sdc $W/nolimit.sdc
set_propagated_clock [all_clocks]
puts "CORNER $corner"
report_check_types -max_slew -max_capacitance -violators
report_check_types -max_slew -max_capacitance -verbose
report_worst_slack -max -digits 3
T
sta -no_splash -exit $W/$corner.tcl > $W/$corner.log 2>&1
echo "== $corner: violators $(grep -cE "VIOLATED" $W/$corner.log)"; grep -B2 -A12 -E "^(max slew|max capacitance)|Pin .*Limit" $W/$corner.log | head -60
done
