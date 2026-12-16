# Generated-project build; MDC actor HDL is unchanged.
namespace eval mdc {
    variable script_dir [file dirname [file normalize [info script]]]
    variable root [file dirname $script_dir]
}
source [file join $mdc::script_dir accelerator_config.tcl]
proc mdc::require_version {} {
    if {![string match "2024.2*" [version -short]]} {
        error "These scripts target Vivado 2024.2; validate another version explicitly before changing the profile"
    }
}
proc mdc::require_ip {vlnv} {
    if {[llength [get_ipdefs -all -quiet $vlnv]] != 1} {error "Required IP unavailable or ambiguous: $vlnv"}
}
proc mdc::one {objects description} {
    if {[llength $objects] != 1} {error "Expected one $description, found [llength $objects]"}
    return [lindex $objects 0]
}
proc mdc::ipin {name} {return [mdc::one [get_bd_intf_pins -quiet $name] $name]}
proc mdc::pin {name} {return [mdc::one [get_bd_pins -quiet $name] $name]}
proc mdc::wire {driver sinks} {
    foreach sink $sinks {connect_bd_net [mdc::pin $driver] [mdc::pin $sink]}
}
proc mdc::link {a b} {connect_bd_intf_net [mdc::ipin $a] [mdc::ipin $b]}
proc mdc::files_below {dir} {
    set result [list]
    foreach f [lsort [glob -nocomplain -directory $dir *]] {
        if {[file isdirectory $f]} {set result [concat $result [mdc::files_below $f]]} else {lappend result $f}
    }
    return $result
}
proc mdc::read_utf8 {path} {
    set f [open $path r]; fconfigure $f -encoding utf-8 -translation lf
    set s [read $f]; close $f; return $s
}
proc mdc::jobs {} {
    if {[info exists ::env(MDC_JOBS)]} {set n $::env(MDC_JOBS)} else {set n 2}
    if {![string is integer -strict $n] || $n < 1} {error "MDC_JOBS must be a positive integer"}
    return $n
}
proc mdc::require_completed {run} {
    set status [get_property STATUS [get_runs $run]]
    if {![string match "*Complete*" $status] || [string match -nocase "*error*" $status]} {
        error "$run did not complete: $status"
    }
}
# Use a fresh output directory. Existing releases are retained for inspection.
proc mdc::new_run_dir {parent} {
    file mkdir $parent
    set dir [file join $parent "run-[clock seconds]-[pid]-[clock clicks]"]
    file mkdir $dir; return $dir
}

proc mdc::write_manifest {path} {
    file copy -force [file join $::mdc::root accelerator.json] $path
}
proc mdc::verify_wrapper {path} {
    global mdc_spec
    set s [mdc::read_utf8 $path]
    set p [dict get $mdc_spec hardware_plan]
    set w [dict get $mdc_spec workload]
    if {![regexp {\mmodule\s+mm_accelerator\M} $s]} {error "Missing mm_accelerator in $path"}
    foreach {param expected} [list         C_S00_AXI_DATA_WIDTH [dict get $p control_data_bits]         C_S00_AXI_ADDR_WIDTH [dict get $p control_addr_bits]         C_S01_AXI_DATA_WIDTH [dict get $p memory_data_bits]         C_S01_AXI_ADDR_WIDTH [dict get $p memory_addr_bits]         INPUT_WORDS [dict get $w packed_words] OUTPUT_WORDS [dict get $w output_words]         OUTPUT_BASE_WORD [expr {[dict get $w output_offset]/8}]] {
        if {![regexp [format {\m%s\M\s*=\s*([0-9]+)\M} $param] $s -> actual]} {error "Missing wrapper parameter $param"}
        if {$actual != $expected} {error "Unexpected $param=$actual, expected $expected"}
    }
}
