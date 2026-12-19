# Constraints for the LibreLane dry run (dry_run_config.yaml).
#
# The top level is `chip_core` (hw/pd/grouper_soc_chip_core.sv), which is the
# core *inside* the padring - its ports are the SoC-side signals (clk, rst_n,
# input_in/pu/pd, bidir_in/out/oe/cs/sl/ie/pu/pd), not the *_PAD ports of
# chip_top. grouper_chip_core.sdc constrains the chip_top names and does not
# match this design; this file is the chip_core equivalent.

current_design $::env(DESIGN_NAME)
set_units -time ns

# clk is a real port on chip_core - no I/O pad in this flow, so no CLOCK_NET
# indirection (the config sets none, and dereferencing it would throw).
set clock_port [lindex $::env(CLOCK_PORT) 0]

puts "\[INFO] Using clock $clock_port…"
create_clock [get_ports $clock_port] -name $clock_port -period $::env(CLOCK_PERIOD)

set input_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]
set output_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]
puts "\[INFO] Setting output delay to: $output_delay_value"
puts "\[INFO] Setting input delay to: $input_delay_value"

set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
if { [info exists ::env(MAX_TRANSITION_CONSTRAINT)] } {
    set_max_transition $::env(MAX_TRANSITION_CONSTRAINT) [current_design]
}
# Max-cap policy (decided 2026-12-14): this design-wide limit (0.2 pF, the
# flow default) holds for DATA nets only. Clock-tree nets are held to the cell
# library's own output limit instead (gf180mcu ss: clkbuf_4 1.42 pF ...
# clkbuf_16 5.65 pF); their slew stays under MAX_TRANSITION_CONSTRAINT here.
# OpenSTA always applies the tighter of this and the library limit, so the
# flow's max-cap checker still counts clock buffers over 0.2 pF (~86 in the
# ACE hz8k build): those are waived. librelane/classic/eco/eco_common.tcl
# (eco_cap_split) reports the data and clock counts separately.
if { [info exists ::env(MAX_CAPACITANCE_CONSTRAINT)] } {
    set_max_capacitance $::env(MAX_CAPACITANCE_CONSTRAINT) [current_design]
}

set clocks [get_clocks $clock_port]

# Inputs: async reset, uart_rx, and the pad-side input values coming back from
# the padring. gpio_*_IN is an input to chip_core even though the pad is
# bidirectional.
#
# chip_core's pad-facing ports are flat scalars named
# <pad name>_<SIGNAL> (signal upper-case, required by the chipathon auto-integration) - `gpio_0_IN` - so these are name globs,
# not bus selects, and the leading `*` is what catches every function prefix.
# `bidir_in[*]` would match nothing and STA would report "[STA-0366] port
# 'bidir_in[*]' not found", leaving the ports with no input delay at all.
set core_input_ports [get_ports {
    rst_n
    uart_rx
    uart_tx_IN
    gpio_*_IN
}]

set_input_delay -min 0                   -clock $clocks $core_input_ports
set_input_delay -max $input_delay_value  -clock $clocks $core_input_ports

# Outputs: everything chip_core drives towards the padring - uart_tx_*, plus each
# GPIO pad's value and its six control lines.
set core_output_ports [get_ports {
    uart_tx_OUT
    uart_tx_OE
    uart_tx_CS
    uart_tx_SL
    uart_tx_IE
    uart_tx_PU
    uart_tx_PD
    uart_tx_PDRV*
    clk_P*
    rst_n_P*
    uart_rx_P*
    gpio_*_PDRV*
    gpio_*_OUT
    gpio_*_OE
    gpio_*_CS
    gpio_*_SL
    gpio_*_IE
    gpio_*_PU
    gpio_*_PD
}]

set_output_delay $output_delay_value -clock $clocks $core_output_ports

# Output load
set cap_load [expr $::env(OUTPUT_CAP_LOAD) / 1000.0]
puts "\[INFO] Setting load to: $cap_load"
set_load $cap_load [all_outputs]

puts "\[INFO] Setting clock uncertainty to: $::env(CLOCK_UNCERTAINTY_CONSTRAINT)"
set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) $clocks

puts "\[INFO] Setting clock transition to: $::env(CLOCK_TRANSITION_CONSTRAINT)"
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) $clocks

puts "\[INFO] Setting timing derate to: $::env(TIME_DERATING_CONSTRAINT)%"
set_timing_derate -early [expr 1-[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]
set_timing_derate -late [expr 1+[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]

if { [info exists ::env(OPENLANE_SDC_IDEAL_CLOCKS)] && $::env(OPENLANE_SDC_IDEAL_CLOCKS) } {
    unset_propagated_clock [all_clocks]
} else {
    set_propagated_clock [all_clocks]
}

# ---------------------------------------------------------------------------
# False paths: intentionally async control signals
# ---------------------------------------------------------------------------
#
# dbg_own (hw/rtl/debug/dbg_ctrl.sv, driven by the status_lock_active reg,
# GRPR-DBG-043) is a debug bus-ownership mode-select, not a per-cycle data
# path - it only moves on a LOCK/UNLOCK/RESUME debug-port event, and
# dbg_ctrl's own FSM already holds LOCK_PENDING for a cycle before dbg_own
# moves (GRPR-DBG-009, dbg_ctrl.sv:343-346) specifically so any in-flight CPU
# access gets one more cycle to complete under mem_ready before ownership
# changes. Job 5342 (first run with the SRAM macro's ss_125C_3v00 lib
# enabled) found 333 of 394 max_ss setup violations fanning out from this one
# net through cpu_ss into spi_m/spi_s/uart_rx/the RAM macro wrappers - worst
# slack -26.86 ns. That's timing pressure on a mode-select signal that was
# never meant to close same-cycle.
# The net does not exist in the GROUPER_LITE build, which has no debug unit.
set dbg_own_nets [get_nets -quiet {*dbg_own}]
if { [llength $dbg_own_nets] > 0 } {
    set_false_path -through $dbg_own_nets
}

# gpio_*_IN, when gpio_sync_en_n[i] is set, bypasses the 2-FF
# synchroniser entirely (grouper_soc_top.sv:68, gpio_in_dig[i] =
# gpio_sync_en_n[i] ? gpio_in[i] : gpio_in_sync[i]) and reaches downstream
# logic combinationally - "a deliberate CDC opt-out... no metastability
# guarantee is made for a bypassed pad" (grouper_soc_top.sv:54-56).
# gpio_sync_en_n is a software-writable register (ahb_gpio_ctrl.sv), not
# tied off, so this is a real path in the netlist: 61 of job 5342's 394
# max_ss violations were gpio_1/gpio_15 taking this route straight into
# cpu_ss. False-pathing the whole port also excepts its port-to-first-
# sync-flop leg, but every GPIO pad input is documented above as an async
# board-level signal ahead of the synchroniser in the first place, so that
# leg was never a real same-cycle check either.
#
# Only gpio_1/gpio_15 violated in job 5342 - the bypass mux is identical on
# all NUM_GPIO pins, so this is a per-run placement artifact, not something
# special about these two. Revisit whether all gpio_*_IN ports should carry
# this exception instead of just the two that happened to fail this run.
set_false_path -from [get_ports {gpio_1_IN gpio_15_IN}]

# uart_rx and every gpio_*_IN are async board-level inputs resolved by the
# 2-FF sync (hw/rtl/common/sync.sv). They have no phase relationship to clk,
# so the port -> first-flop leg is not a real setup/hold check. With min input
# delay 0 and CTS insertion delay on the flop clock it shows up as a hold
# violation that repair_timing cannot close (job 9541 stalled on
# u_uart_rx.u_sync._0_/D). False path, not multicycle: there is no edge
# relationship to relax. The sync's stage1 -> stage2 path stays timed.
#
# Except the QSPI SIO pads (gpio_11..14 = SIO0..SIO3, hw/rtl/io_ss.sv). To read
# the PSRAM at CLKDIV 0, as the tCEM policy requires (hw/rtl/qspi/ahb_qspi.sv),
# firmware bypasses their synchronisers (gpio_sync_en_n), so read data goes
# from the pad straight into the engine's rx_shift. That is a synchronous,
# source-synchronous path, not an async one: SCK (gpio_8) falls on HCLK edge
# T, the PSRAM launches the next data on that falling edge, and the engine
# samples it on edge T+1 (the rising SCK edge). So it is timed.
#
# SCK is described as a clock generated on its pad, HCLK/2 (the CLKDIV 0 rate;
# slower CLKDIVs only add margin), so STA includes the SCK launch inside
# chip_core: clock insertion, clk->Q and the route through io_ss to the port.
# The SIO input delays are then the part outside chip_core, relative to SCK's
# falling edge:
#   max: output pad 13.8 + board 1 + APS6404L tCLQV 7 + board 1 + input pad 4.0
#        = 26.8 ns, rounded up to 30.
#   min: output pad 2.3 + device output hold 1 + input pad 0.9 = 4.2, rounded down to 2.
# Pad delays are from the PDK's gf180mcu_fd_io__bi_t liberty (the pad A12's
# pad map uses), with PDRV0/1 = 0 as grouper_soc_chip_core ties them:
#   output A->PAD, ss_125C_2v97, slow slew (SL=1), 20 pF load: 13.75 ns (max)
#   output A->PAD, ff_n40C_3v63, fast slew, 5 pF load:          2.27 ns (min)
#   input PAD->Y, ss_125C_2v97: 4.04 ns (max); ff_n40C_3v63: 0.87 ns (min)
# 20 pF covers the PSRAM pin (6 pF) plus a board trace and a probe. This also times
# the port -> first synchroniser flop leg of these four pads, which closes
# trivially at 10 MHz. SCK keeps its own output delay check as an output.
set qspi_sio_in_ports [get_ports {gpio_11_IN gpio_12_IN gpio_13_IN gpio_14_IN}]
set async_in_ports [get_ports uart_rx]
for {set i 0} {$i < 20} {incr i} {
    if {$i >= 11 && $i <= 14} { continue }
    set port [get_ports -quiet gpio_${i}_IN]
    if { [llength $port] > 0 } { set async_in_ports [concat $async_in_ports $port] }
}
set_false_path -from $async_in_ports
create_generated_clock -name qspi_sck -source [get_ports $clock_port] -divide_by 2 [get_ports gpio_8_OUT]
set_input_delay -max 30 -clock qspi_sck -clock_fall $qspi_sio_in_ports
set_input_delay -min 2  -clock qspi_sck -clock_fall $qspi_sio_in_ports
# Only the engine's receive flops and the pad synchronisers sample SIO in step
# with SCK. Anything else that sees a bypassed SIO pad (a GPIO_IN read by the
# CPU) samples it asynchronously, like any other GPIO input, so those
# endpoints stay false paths.
set sio_async_endpoints {}
foreach reg [all_registers] {
    set name [get_full_name $reg]
    if { ![string match {*u_periph_ss.u_qspi.*} $name] && ![string match {*gen_gpio_sync*} $name] } {
        lappend sio_async_endpoints $reg
    }
}
if { [llength $sio_async_endpoints] > 0 } {
    set_false_path -from $qspi_sio_in_ports -to $sio_async_endpoints
}
set_false_path -from $qspi_sio_in_ports -to [all_outputs]

# ---------------------------------------------------------------------------
# Multicycle: global reset tree
# ---------------------------------------------------------------------------
#
# hw/rtl/common/reset_controller.sv releases rst_n with the SoC clock stopped
# and only restarts it 2**CTR_WIDTH cycles later (CTR_WIDTH = 3 in
# grouper_soc_top.sv), and asserts it on the same edge the clock stops. So no
# flop on the reset tree sees a clock edge within 8 cycles of rst_n moving,
# and the recovery/removal checks across the ~1000-load tree (job 4315's
# worst setup path was this net's buffer tree) only need to close in 8.
#
# Anchored on the explicitly instantiated root buffer
# (hw/pd/tech/gf180mcu_rst_buf_mapped.v, reached as
# u_grouper_soc_top.u_glbl_rst_buf.u_rst_buf.u_buf) because the controller's
# output flop has no stable name once flattened. Leading glob for the same
# reason as *dbg_own above.
# -hold 7 keeps the removal check at the launch edge rather than moving it
# with the setup multiplier. If CTR_WIDTH changes, change these with it.
set rst_root [get_pins {*u_glbl_rst_buf.u_rst_buf.u_buf/Z}]
if { [llength $rst_root] == 0 } {
    puts "\[WARNING] reset root buffer u_glbl_rst_buf.u_rst_buf.u_buf/Z not found - reset multicycle NOT applied"
} else {
    set_multicycle_path -setup 8 -through $rst_root
    set_multicycle_path -hold  7 -through $rst_root
}

# ---------------------------------------------------------------------------
# JTAG: TCK is a second clock, asynchronous to the system clock. The crossing
# is inside hazard3_apb_async_bridge.
# ---------------------------------------------------------------------------
if { [llength [get_ports -quiet jtag_tck]] > 0 } {
    create_clock [get_ports jtag_tck] -name jtag_tck -period 100
    set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) [get_clocks jtag_tck]
    set_clock_groups -asynchronous -group [get_clocks $clock_port] -group [get_clocks jtag_tck]
    set_input_delay  20 -clock jtag_tck [get_ports {jtag_tms jtag_tdi}]
    set_output_delay 20 -clock jtag_tck [get_ports jtag_tdo_OUT]
    set_false_path -to [get_ports {jtag_*_PU jtag_*_PD jtag_tdo_OE jtag_tdo_CS jtag_tdo_SL jtag_tdo_IE jtag_tdo_PDRV*}]
}

# ---------------------------------------------------------------------------
# Propagate every clock. The block near the top runs before qspi_sck and
# jtag_tck exist, so on its own it leaves those two ideal (signoff7 review,
# 19 Dec 2026). Applying it again here, after the last create_*clock, times
# their real insertion delay and skew.
# ---------------------------------------------------------------------------
if { [info exists ::env(OPENLANE_SDC_IDEAL_CLOCKS)] && $::env(OPENLANE_SDC_IDEAL_CLOCKS) } {
    unset_propagated_clock [all_clocks]
} else {
    set_propagated_clock [all_clocks]
}
