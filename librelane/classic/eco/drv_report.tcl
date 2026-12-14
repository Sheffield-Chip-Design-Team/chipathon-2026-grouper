# Group max-slew / max-cap violations by net, for one corner, on a routed
# design with its RCX SPEF: driver cell, fanout, net cap, wire length, whether
# it is a clock net, worst slew on the net. Prints one DRV line per net.
#
#   ECO_IN_ODB, ECO_SPEF, ECO_CORNER, ECO_TCL_DIR, ECO_SDC, ECO_LIBS_<corner>

source $::env(ECO_TCL_DIR)/eco_common.tcl
set corner $::env(ECO_CORNER)
eco_load $::env(ECO_IN_ODB) [list $corner]
read_spef -corner $corner $::env(ECO_SPEF)
set block [ord::get_db_block]
set dbu [$block getDbUnitsPerMicron]

# Half-perimeter of the net's pins, um (dbWire::getLength isn't usable from Tcl).
proc net_len_um {dbnet dbu} {
    set xs {}; set ys {}
    foreach it [$dbnet getITerms] {
        set bb [[$it getInst] getBBox]
        lappend xs [$bb xMin]; lappend ys [$bb yMin]
    }
    foreach bt [$dbnet getBTerms] {
        set bb [$bt getBBox]
        lappend xs [$bb xMin]; lappend ys [$bb yMin]
    }
    if { [llength $xs] < 2 } { return 0 }
    set xs [lsort -integer $xs]; set ys [lsort -integer $ys]
    return [format %.0f [expr {([lindex $xs end] - [lindex $xs 0] + [lindex $ys end] - [lindex $ys 0]) / double($dbu)}]]
}

proc report_net {kind net corner dbu} {
    set drv [lindex [get_pins -of_objects $net -filter "direction==output"] 0]
    if { $drv eq "" } {
        set dcell port
        set dpin [get_full_name $net]
    } else {
        set dpin [get_full_name $drv]
        set dcell [get_property [get_cells -of_objects $drv] ref_name]
    }
    set fo [expr {[llength [get_pins -of_objects $net]] - 1}]
    if { [catch {set dbnet [sta::sta_to_db_net $net]}] } { set dbnet NULL }
    set len [expr {$dbnet eq "NULL" ? 0 : [net_len_um $dbnet $dbu]}]
    set sig [expr {$dbnet eq "NULL" ? "?" : [$dbnet getSigType]}]
    set isclk [expr {[string match "clkbuf*" [file tail $dpin]] || [string match "*clkbuf*" $dcell] || [string match "*icg*" $dcell]}]
    set cap ?
    if { $drv ne "" } { catch {set cap [format %.3f [sta::Pin_capacitance_internal $drv]]} }
    set worst 0
    foreach p [get_pins -of_objects $net] {
        if { [catch {set s [get_property $p slew_max]}] } { set s 0 }
        if { $s > $worst } { set worst $s }
    }
    puts [format "DRV %-4s %-60s %-36s fo %4d cap %s hpwl %6s um sig %s clk %s slew %.2f" \
        $kind $dpin $dcell $fo $cap $len $sig $isclk $worst]
}

# report_check_types gives pins; collect the nets they sit on.
foreach {tag flag} {slew -max_slew cap -max_capacitance} {
    set f [file tempfile tf]
    close $f
    report_check_types $flag -violators -corner $corner > $tf
    set nets [dict create]
    set fh [open $tf]
    while { [gets $fh line] >= 0 } {
        if { ![string match "*VIOLATED*" $line] } { continue }
        set name [lindex $line 0]
        set pin [get_pins -quiet $name]
        if { $pin eq "" } {
            set port [get_ports -quiet $name]
            if { $port eq "" } { continue }
            set net [get_nets -quiet -of_objects $port]
        } else {
            set net [get_nets -quiet -of_objects $pin]
        }
        if { $net eq "" } { continue }
        dict set nets [get_full_name $net] $net
    }
    close $fh
    puts "DRVSUM $tag nets [dict size $nets]"
    dict for {n net} $nets {
        if { [catch {report_net $tag $net $corner $::dbu} err] } { puts "DRVERR $n: $err" }
    }
}
