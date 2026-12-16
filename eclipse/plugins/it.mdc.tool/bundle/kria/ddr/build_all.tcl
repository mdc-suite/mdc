set script_dir [file dirname [file normalize [info script]]]
source [file join $script_dir generate_ip.tcl]
source [file join $script_dir generate_top.tcl]
