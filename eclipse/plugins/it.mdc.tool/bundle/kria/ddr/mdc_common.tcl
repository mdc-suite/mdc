# In the extracted directory: vivado -mode batch -source scripts/build_all.tcl
# Pass -tclargs bd to stop after block-design validation.
proc one {v what} {if {[llength $v]!=1} {error "Expected one $what, got: $v"}; return [lindex $v 0]}
proc findhdl {d} {
    set r {}
    foreach f [lsort [glob -nocomplain -directory $d *]] {
        if {[string match tb_* [file tail $f]]} {continue}
        if {[file isdirectory $f]} {lappend r {*}[findhdl $f]} elseif {[file extension $f] in {.v .sv .vh .svh .vhd .vhdl .dat .mem .xci .xcix}} {lappend r $f}
    }
    return $r
}
proc bp {bus k v} {
    set p [ipx::get_bus_parameters -quiet $k -of_objects $bus]
    if {![llength $p]} {set p [ipx::add_bus_parameter $k $bus]}
    set_property value $v $p
}
proc busif {ip name type abstr mode} {
    set b [ipx::add_bus_interface $name $ip]
    set_property -dict [list bus_type_vlnv $type abstraction_type_vlnv $abstr interface_mode $mode] $b
    return $b
}
proc mapport {ip b logical physical} {
    one [ipx::get_ports -quiet $physical -of_objects $ip] "RTL port $physical"
    set_property physical_name $physical [ipx::add_port_map $logical $b]
}
proc wirepins {source args} {
    set pins [list [one [get_bd_pins -quiet $source] $source]]
    foreach a $args {lappend pins [one [get_bd_pins -quiet $a] $a]}
    connect_bd_net {*}$pins
}
proc joinifs {a b} {connect_bd_intf_net [one [get_bd_intf_pins -quiet $a] $a] [one [get_bd_intf_pins -quiet $b] $b]}
proc completed {run} {
    wait_on_run $run
    set s [get_property STATUS [get_runs $run]]
    if {![string match "*Complete*" $s] || [string match -nocase "*error*" $s]} {error "$run: $s"}
}
if {![string match {2024.2*} [version -short]]} {error "Use Vivado 2024.2.x and the KV260 SOM board files (1.4)"}
if {$argc>1 || ($argc==1 && [lindex $argv 0] ni {bd bit})} {error "Expected -tclargs bd or bit"}
set root [file dirname [file dirname [file normalize [info script]]]]
source [file join $root scripts accelerator_config.tcl]
one [get_board_parts -quiet $board] $board
