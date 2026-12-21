source [file dirname [info script]]/sta.tcl
report_checks -path_delay min -group_path_count 20000 -endpoint_path_count 1 -slack_max 1.0 -format json -fields {slew cap input_pins} -digits 4 > $::env(OUT)/hold.json
