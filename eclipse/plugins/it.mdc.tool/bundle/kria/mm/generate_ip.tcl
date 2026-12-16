# Package original MDC memory-mapped TIL for Vivado 2024.2.
source [file join [file dirname [info script]] mdc_common.tcl]
mdc::require_version
set target [dict get $mdc_spec target]
set part [dict get $target part]
set board [dict get $target board_part]
mdc::one [get_board_parts -quiet $board] "installed board part $board"
set source_hdl [file join $mdc::root mm_accelerator hdl]
mdc::verify_wrapper [file join $source_hdl mm_accelerator.v]
set ip_run [mdc::new_run_dir [file join $mdc::root build ip [dict get $target name]]]
set package_dir [file join $ip_run acc_ip]
file mkdir $package_dir
file copy $source_hdl [file join $package_dir hdl]
create_project mm_accelerator [file join $ip_run project] -part $part
set_property board_part $board [current_project]
set_property target_language Verilog [current_project]
set source_count 0
foreach f [mdc::files_below [file join $package_dir hdl]] {
    set ext [string tolower [file extension $f]]
    # Old generated testbenches are incompatible with this wrapper.
    if {[string match tb_* [file tail $f]]} {continue}
    if {$ext in {.v .sv .vh .svh .vhd .vhdl .mem .dat .xci .xcix}} {
        add_files -norecurse $f
        incr source_count
        if {$ext in {.vhd .vhdl} && [regexp {/lib/([^/]+)/} [string map {\\ /} $f] -> lib]} {
            set_property library $lib [get_files $f]
        }
    } elseif {$ext eq ".tcl"} {
        error "Unexpected HDL generation Tcl $f; generate dependent IP before packaging"
    }
}
if {$source_count == 0} {error "No HDL sources"}
set_property top mm_accelerator [current_fileset]
update_compile_order -fileset sources_1
ipx::package_project -root_dir $package_dir -vendor user.org -library user -taxonomy /UserIP -set_current true
set core [ipx::current_core]
set_property name mm_accelerator $core
set_property version 1.0 $core
set_property core_revision 7 $core
# IP-XACT add commands may return a structured handle, not a singleton
# collection. Always re-query after creation and check the NAME property.
proc mdc::bus_parameter {bus name value} {
    set obj [ipx::get_bus_parameters -quiet $name -of_objects $bus]
    if {$obj eq ""} {
        ipx::add_bus_parameter $name $bus
        set obj [ipx::get_bus_parameters -quiet $name -of_objects $bus]
    }
    if {$obj eq ""} {
        error "Cannot find bus parameter $name on [get_property NAME $bus] after creation"
    }
    set names [get_property NAME $obj]
    if {$names ne $name} {
        # Explicit exact-name filtering within the same interface.
        set obj [ipx::get_bus_parameters -quiet -of_objects $bus -filter [format {NAME == "%s"} $name]]
        if {$obj eq "" || [get_property NAME $obj] ne $name} {
            error "Ambiguous bus parameter $name on [get_property NAME $bus]; initial names: $names; handles: $obj"
        }
    }
    set_property VALUE $value $obj
    puts "MDC IP parameter: [get_property NAME $bus].$name = [get_property VALUE $obj]"
}
# Preserve both original slave interfaces. No AXI master or AXI-Stream.
set plan [dict get $mdc_spec hardware_plan]
foreach {bus protocol block_name usage bits addr_bits range_bytes} [list s00_axi AXI4LITE s00_axi_reg register [dict get $plan control_data_bits] [dict get $plan control_addr_bits] [dict get $plan control_range_bytes] s01_axi AXI4 s01_axi_mem memory [dict get $plan memory_data_bits] [dict get $plan memory_addr_bits] [dict get $plan memory_range_bytes]] {
    set iface [mdc::one [ipx::get_bus_interfaces $bus -of_objects $core] "$bus interface"]
    if {![string equal -nocase [get_property interface_mode $iface] slave]} {error "$bus must be a slave"}
    mdc::bus_parameter $iface PROTOCOL $protocol
    mdc::bus_parameter $iface DATA_WIDTH $bits
    mdc::bus_parameter $iface ADDR_WIDTH $addr_bits
    set mm [mdc::one [ipx::get_memory_maps $bus -of_objects $core] "$bus memory map"]
    foreach b [ipx::get_address_blocks -of_objects $mm] {ipx::remove_address_block [get_property NAME $b] $mm}
    ipx::add_address_block $block_name $mm
    set block [ipx::get_address_blocks -quiet $block_name -of_objects $mm]
    if {$block eq "" || [get_property NAME $block] ne $block_name} {
        error "Cannot uniquely retrieve address block $block_name for $bus"
    }
    set_property usage $usage $block
    set_property base_address 0 $block
    set_property range $range_bytes $block
    set_property width $bits $block
    ipx::associate_bus_interfaces -busif $bus -clock ${bus}_aclk $core
    set clock_if [mdc::one [ipx::get_bus_interfaces ${bus}_aclk -of_objects $core] "$bus clock interface"]
    mdc::bus_parameter $clock_if ASSOCIATED_RESET ${bus}_aresetn
}
# Retain the original optional-USER port enablement scheme. Default ID width is 1.
# Explicitly disable the zero-width USER sidebands in metadata rather than
# treating the legacy [-1:0] declarations as two-bit active USER signals.
set full [mdc::one [ipx::get_bus_interfaces s01_axi -of_objects $core] "s01_axi"]
foreach {signal param} {awid ID_WIDTH bid ID_WIDTH arid ID_WIDTH rid ID_WIDTH awuser AWUSER_WIDTH aruser ARUSER_WIDTH wuser WUSER_WIDTH ruser RUSER_WIDTH buser BUSER_WIDTH} {
    set port [mdc::one [ipx::get_ports s01_axi_$signal -of_objects $core] "s01_axi_$signal"]
    set_property enablement_dependency [format {spirit:decode(id('MODELPARAM_VALUE.C_S01_AXI_%s'))>0} $param] $port
}
foreach param {AWUSER_WIDTH ARUSER_WIDTH WUSER_WIDTH RUSER_WIDTH BUSER_WIDTH} {mdc::bus_parameter $full $param 0}
mdc::bus_parameter $full ID_WIDTH 1
mdc::bus_parameter $full SUPPORTS_NARROW_BURST 0
# Do not install the 2017.1 bd callback or bare-metal BSP metadata.
# The explicit slave maps and common clock replace that integration machinery.
ipx::create_xgui_files $core
foreach group [ipx::get_file_groups -of_objects $core] {
    foreach f [ipx::get_files -of_objects $group] {
        set name [get_property NAME $f]
        set absolute [file normalize [file join $package_dir $name]]
        set prefix "[file normalize $package_dir]/"
        if {[string first $prefix $absolute] != 0 || ![file isfile $absolute]} {error "Nonportable or missing IP-XACT file: $name"}
        set_property name [string range $absolute [string length $prefix] end] $f
    }
}
ipx::check_integrity $core
ipx::update_checksums $core
ipx::save_core $core
mdc::write_manifest [file join $package_dir accelerator.json]
set f [open [file join $package_dir build_spec.txt] w]; puts $f $mdc_spec; close $f
close_project
set pointer [file join $mdc::script_dir packaged_ip_[dict get $target name].path]
set f [open ${pointer}.tmp w]; puts $f $package_dir; close $f
file rename -force ${pointer}.tmp $pointer
puts "MDC memory-mapped packaged IP: $package_dir"
