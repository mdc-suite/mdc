source [file join [file dirname [info script]] mdc_common.tcl]
set run [file join $root build ip "run-[clock seconds]-[pid]"]
set ipdir [file join $run repo mdc_direct]
file mkdir $ipdir
file copy [file join $root mm_accelerator hdl] [file join $ipdir hdl]
create_project pkg [file join $run packaging] -part $part
set_property target_language Verilog [current_project]
foreach f [findhdl [file join $ipdir hdl]] {
    add_files -norecurse $f
    # Preserve Vivado's automatically inferred type for .dat/.mem files.
}
set_property top mdc_direct [current_fileset]
update_compile_order -fileset sources_1
ipx::package_project -root_dir $ipdir -vendor research.local -library mdc -taxonomy /UserIP -set_current true
set ip [ipx::current_core]
set_property -dict {name mdc_direct version 1.0 display_name {MDC - direct DDR}} $ip
# Build the interface maps explicitly so read-only/write-only buses are unambiguous.
foreach o [ipx::get_bus_interfaces -of_objects $ip] {ipx::remove_bus_interface [get_property NAME $o] $ip}
foreach o [ipx::get_memory_maps -of_objects $ip] {ipx::remove_memory_map [get_property NAME $o] $ip}
foreach o [ipx::get_address_spaces -of_objects $ip] {ipx::remove_address_space [get_property NAME $o] $ip}
set lite {AWADDR AWPROT AWVALID AWREADY WDATA WSTRB WVALID WREADY BRESP BVALID BREADY ARADDR ARPROT ARVALID ARREADY RDATA RRESP RVALID RREADY}
set readbus {ARADDR ARLEN ARSIZE ARBURST ARCACHE ARPROT ARLOCK ARQOS ARVALID ARREADY RDATA RRESP RLAST RVALID RREADY}
set writebus {AWADDR AWLEN AWSIZE AWBURST AWCACHE AWPROT AWLOCK AWQOS AWVALID AWREADY WDATA WSTRB WLAST WVALID WREADY BRESP BVALID BREADY}
foreach {name mode rw wires} [list s_axi_control slave READ_WRITE $lite m_axi_gmem_arg0 master READ_ONLY $readbus m_axi_gmem_arg1 master WRITE_ONLY $writebus] {
    set b [busif $ip $name xilinx.com:interface:aximm:1.0 xilinx.com:interface:aximm_rtl:1.0 $mode]
    foreach pin $wires {mapport $ip $b $pin ${name}_[string tolower $pin]}
    bp $b READ_WRITE_MODE $rw
    if {$mode eq "slave"} {
        bp $b PROTOCOL AXI4LITE; bp $b ADDR_WIDTH 16; bp $b DATA_WIDTH 32
        set mm [ipx::add_memory_map $name $ip]
        set block [ipx::add_address_block Reg $mm]
        set_property -dict {usage register base_address 0 range 65536 width 32} $block
        set_property slave_memory_map_ref $name $b
    } else {
        bp $b PROTOCOL AXI4; bp $b ADDR_WIDTH 40; bp $b DATA_WIDTH 64
        bp $b MAX_BURST_LENGTH 16
        set space [ipx::add_address_space $name $ip]
        set_property -dict {range 1099511627776 width 64} $space
        set_property master_address_space_ref $name $b
    }
}
set c [busif $ip ap_clk xilinx.com:signal:clock:1.0 xilinx.com:signal:clock_rtl:1.0 slave]
mapport $ip $c CLK ap_clk
bp $c ASSOCIATED_BUSIF s_axi_control:m_axi_gmem_arg0:m_axi_gmem_arg1
bp $c ASSOCIATED_RESET ap_rst_n
set r [busif $ip ap_rst_n xilinx.com:signal:reset:1.0 xilinx.com:signal:reset_rtl:1.0 slave]
mapport $ip $r RST ap_rst_n
bp $r POLARITY ACTIVE_LOW
ipx::create_xgui_files $ip
ipx::update_checksums $ip
ipx::check_integrity $ip
ipx::save_core $ip
close_project

set fp [open [file join $root build packaged_ip.path] w]
puts $fp $ipdir
close $fp

file copy -force [file join $root accelerator.json] [file join $ipdir accelerator.json]
