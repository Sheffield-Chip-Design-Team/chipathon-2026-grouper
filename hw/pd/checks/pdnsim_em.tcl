# PDNSim IR/EM on final/ with every net at 0.5 activity (pessimistic). Sources on
# the straps (-source_type STRAPS), so this covers the internal grid, not the
# west-edge entry: see em_entry.py for that.
# Env: REPO PDK_ROOT CORNER RC V
set R $::env(REPO); set c $::env(CORNER); set rc $::env(RC)
set P $::env(PDK_ROOT)/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib
read_db $R/final/odb/grouper_soc_chip_core.odb
read_liberty $P/gf180mcu_fd_sc_mcu7t5v0__$c.lib
read_liberty $R/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__$c.lib
read_sdc $R/final/sdc/grouper_soc_chip_core.sdc
set_propagated_clock [all_clocks]
read_spef $R/final/spef/$rc/grouper_soc_chip_core.$rc.spef
# Initialise power analysis before overriding activity: on OpenROAD 26Q3/26Q4 a
# set_power_activity before the first report_power leaves the sequential
# cells' power NaN, and PDNSim then returns inf IR drop and NaN currents.
report_power > /dev/null
set_power_activity -global -activity 0.5
set_power_activity -input -activity 0.5
set_pdnsim_net_voltage -net VDD -voltage $::env(V)
set_pdnsim_net_voltage -net VSS -voltage 0
analyze_power_grid -net VDD -source_type STRAPS -enable_em -em_outfile em_vdd_straps.rpt -voltage_file v_vdd_straps.rpt
report_power
write_pg_spice -net VDD -source_type STRAPS vdd_straps.sp
