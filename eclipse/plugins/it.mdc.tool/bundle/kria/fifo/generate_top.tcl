# Build a CPU-accessed AXI4-Stream FIFO bridge. No DMA or DDR master.
source [file join [file dirname [info script]] mdc_common.tcl]
mdc::require_version
set target [dict get $mdc_spec target]
set plan [dict get $mdc_spec hardware_plan]
set stream_bits [dict get $plan stream_bits]
set stream_bytes [expr {$stream_bits / 8}]
set board_name [dict get $target name]
set board [dict get $target board_part]
set package_dir [string trim [mdc::read_utf8 [file join $mdc::script_dir packaged_ip_${board_name}.path]]]
if {[string trim [mdc::read_utf8 [file join $package_dir build_spec.txt]]] ne $mdc_spec} {
    error "Packaged IP configuration differs; rerun generate_ip.tcl with the same environment"
}
mdc::one [get_board_parts -quiet $board] "installed board part $board"
set top_run [mdc::new_run_dir [file join $mdc::root build top $board_name]]
create_project mdc_stream_nodma_${board_name} [file join $top_run project] -part [dict get $target part]
set_property board_part $board [current_project]
set_property target_language Verilog [current_project]
set_property ip_repo_paths [list $package_dir] [current_project]
update_ip_catalog
# Resolve the installed FIFO version in the 2024.2 catalog .
set defs [get_ipdefs -all -quiet xilinx.com:ip:axi_fifo_mm_s:*]
if {![llength $defs]} {error "AXI4-Stream FIFO IP is not installed"}
set fifo_vlnv [lindex [lsort -dictionary [get_property VLNV $defs]] end]
puts "MDC selected FIFO IP: $fifo_vlnv"
foreach vlnv {xilinx.com:ip:zynq_ultra_ps_e:3.5 xilinx.com:ip:axi_interconnect:2.1 xilinx.com:ip:proc_sys_reset:5.0 xilinx.com:ip:xlconstant:1.1 user.org:user:s_accelerator:1.0} {mdc::require_ip $vlnv}
create_bd_design design_1
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 ps
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} [get_bd_cells ps]
set_property -dict [list CONFIG.PSU__USE__M_AXI_GP0 1 CONFIG.PSU__USE__M_AXI_GP1 0 CONFIG.PSU__USE__M_AXI_GP2 0 CONFIG.PSU__USE__S_AXI_GP0 0 CONFIG.PSU__FPGA_PL0_ENABLE 1 CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ [dict get $plan clock_mhz]] [get_bd_cells ps]
set clk ps/pl_clk0
set freq_property CONFIG.PSU__CRL_APB__PL0_REF_CTRL__ACT_FREQMHZ
create_bd_cell -type ip -vlnv user.org:user:s_accelerator:1.0 accelerator
create_bd_cell -type ip -vlnv $fifo_vlnv fifo
# Resolve case-insensitively from the installed IP, fail rather than silently
# using the wrong width/interface type. Print all properties on mismatch.
proc fifo_config {name value} {
    set cell [get_bd_cells fifo]
    set matches [lsearch -all -inline -nocase -exact [list_property $cell] CONFIG.$name]
    if {[llength $matches] != 1} {error "Missing FIFO CONFIG.$name; installed properties: [list_property $cell]"}
    set prop [lindex $matches 0]
    set_property $prop $value $cell
    puts "FIFO $prop = [get_property $prop $cell]"
}
fifo_config C_DATA_INTERFACE_TYPE 1
fifo_config C_S_AXI4_DATA_WIDTH $stream_bits
fifo_config C_USE_TX_DATA 1
fifo_config C_USE_RX_DATA 1
fifo_config C_USE_TX_CTRL 0
fifo_config C_USE_TX_CUT_THROUGH 0
fifo_config C_USE_RX_CUT_THROUGH 0
fifo_config C_TX_FIFO_DEPTH [dict get $plan fifo_depth]
fifo_config C_RX_FIFO_DEPTH [dict get $plan fifo_depth]
# In AXI4 mode the data-path widths follow S_AXI4_DATA_WIDTH. If exposed,
# inspect them after validation rather than assuming independent properties.
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 fabric
set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI 3] [get_bd_cells fabric]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset
set_property -dict [list CONFIG.C_EXT_RESET_HIGH 0 CONFIG.C_AUX_RESET_HIGH 1] [get_bd_cells reset]
foreach {name width value} {zero 1 0 one 1 1 zero32 32 0} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 $name
    set_property -dict [list CONFIG.CONST_WIDTH $width CONFIG.CONST_VAL $value] [get_bd_cells $name]
}
# All interfaces are synchronous, including the accelerator datapath.
mdc::wire $clk {ps/maxihpm0_fpd_aclk fabric/ACLK fabric/S00_ACLK fabric/M00_ACLK fabric/M01_ACLK fabric/M02_ACLK reset/slowest_sync_clk accelerator/s00_axi_aclk accelerator/s00_axis_aclk accelerator/m00_axis_aclk}
mdc::wire ps/pl_resetn0 {reset/ext_reset_in}
mdc::wire zero/dout {reset/aux_reset_in reset/mb_debug_sys_rst}
mdc::wire one/dout {reset/dcm_locked}
mdc::wire reset/interconnect_aresetn {fabric/ARESETN fabric/S00_ARESETN fabric/M00_ARESETN fabric/M01_ARESETN fabric/M02_ARESETN}
mdc::wire reset/peripheral_aresetn {accelerator/s00_axi_aresetn accelerator/s00_axis_aresetn accelerator/m00_axis_aresetn}
# PG080 defines a common clock/reset; some releases expose a second AXI4 clock.
proc fifo_pin {candidates} {
    foreach name $candidates {
        set p [get_bd_pins -quiet fifo/$name]
        if {[llength $p] == 1} {return fifo/$name}
    }
    error "Missing FIFO pin from $candidates; available: [get_bd_pins -of_objects [get_bd_cells fifo]]"
}
mdc::wire $clk [list [fifo_pin {s_axi_aclk axi_aclk}]]
mdc::wire reset/peripheral_aresetn [list [fifo_pin {s_axi_aresetn axi_aresetn}]]
foreach pin {s_axi4_aclk s_axi_full_aclk} {if {[llength [get_bd_pins -quiet fifo/$pin]]} {mdc::wire $clk [list fifo/$pin]}}
foreach pin {s_axi4_aresetn s_axi_full_aresetn} {if {[llength [get_bd_pins -quiet fifo/$pin]]} {mdc::wire reset/peripheral_aresetn [list fifo/$pin]}}
mdc::wire zero32/dout {accelerator/s00_axis_data_count}
proc fifo_iface {candidates} {
    foreach name $candidates {
        if {[llength [get_bd_intf_pins -quiet fifo/$name]] == 1} {return fifo/$name}
    }
    error "Missing FIFO interface from $candidates; available: [get_bd_intf_pins -of_objects [get_bd_cells fifo]]"
}
set fifo_ctl [fifo_iface {S_AXI S_AXI_LITE S_AXI_CTRL}]
set fifo_data [fifo_iface {S_AXI4 S_AXI_FULL S_AXI_DATA}]
set tx [fifo_iface {AXI_STR_TXD M_AXIS_TXD M_AXIS}]
set rx [fifo_iface {AXI_STR_RXD S_AXIS_RXD S_AXIS}]
mdc::link ps/M_AXI_HPM0_FPD fabric/S00_AXI
mdc::link fabric/M00_AXI accelerator/s00_axi
mdc::link fabric/M01_AXI $fifo_ctl
mdc::link fabric/M02_AXI $fifo_data
mdc::link $tx accelerator/s00_axis
mdc::link accelerator/m00_axis $rx
set space [mdc::one [get_bd_addr_spaces -quiet ps/Data] "PS Data address space"]
foreach {iface base} [list accelerator/s00_axi [dict get $plan control_base] $fifo_ctl [dict get $plan fifo_control_base] $fifo_data [dict get $plan fifo_data_base]] {
    set seg [mdc::one [get_bd_addr_segs -quiet -of_objects [mdc::ipin $iface]] "$iface address segment"]
    assign_bd_address -offset $base -range [dict get $plan range_bytes] -target_address_space $space $seg -force
}
validate_bd_design
# Check that both streams and the FIFO data bus match the wrapper.
foreach {iface property expected} [list $fifo_data CONFIG.DATA_WIDTH $stream_bits $fifo_ctl CONFIG.DATA_WIDTH 32 $tx CONFIG.TDATA_NUM_BYTES $stream_bytes $rx CONFIG.TDATA_NUM_BYTES $stream_bytes accelerator/s00_axis CONFIG.TDATA_NUM_BYTES $stream_bytes accelerator/m00_axis CONFIG.TDATA_NUM_BYTES $stream_bytes] {
     set pin [mdc::ipin $iface]
    if {$property ni [list_property $pin]} {error "Cannot verify $iface $property; inspect the BD interface properties"}
    set width [get_property $property $pin]
    if {$width ne "$expected"} {error "$iface $property=$width, expected $expected"}
}
save_bd_design
set actual_freq "unavailable"
if {$freq_property in [list_property [get_bd_cells ps]]} {set actual_freq [get_property $freq_property [get_bd_cells ps]]}
puts "Requested PL clock: [dict get $plan clock_mhz] MHz; reported actual: $actual_freq MHz"
set f [open [file join $top_run clock_mhz.txt] w]; puts $f "requested=[dict get $plan clock_mhz]\nactual=$actual_freq"; close $f
set bd [mdc::one [get_files */design_1.bd] "design_1.bd"]
write_bd_tcl -force [file join $top_run design_1.tcl]
file copy [file join $package_dir accelerator.json] [file join $top_run accelerator.json]
if {[info exists ::env(MDC_BD_ONLY)] && $::env(MDC_BD_ONLY) eq "1"} {
    puts "MDC stream without DMA block design validated: $top_run"
    close_project
} else {
    generate_target all $bd
    set wrapper [make_wrapper -files $bd -top]
    add_files -norecurse $wrapper
    set_property top design_1_wrapper [current_fileset]
    update_compile_order -fileset sources_1
    launch_runs synth_1 -jobs [mdc::jobs]
    wait_on_run synth_1
    mdc::require_completed synth_1
    launch_runs impl_1 -to_step write_bitstream -jobs [mdc::jobs]
    wait_on_run impl_1
    mdc::require_completed impl_1
    open_run impl_1
    report_timing_summary -file [file join $top_run timing_summary.rpt]
    report_utilization -file [file join $top_run utilization.rpt]
    report_utilization -hierarchical -file [file join $top_run utilization_hierarchical.rpt]
    report_clocks -file [file join $top_run clocks.rpt]
    report_drc -file [file join $top_run drc.rpt]
    foreach type {max min} {
        set paths [get_timing_paths -delay_type $type -max_paths 1]
        if {[llength $paths] == 0 || [get_property SLACK [lindex $paths 0]] < 0} {error "Missing or failing $type timing; inspect $top_run"}
    }
    set bit [file join [get_property DIRECTORY [get_runs impl_1]] design_1_wrapper.bit]
    if {![file isfile $bit]} {error "Implementation produced no bitstream"}
    file copy $bit [file join $top_run design_1_wrapper.bit]
    write_hw_platform -fixed -include_bit -force -file [file join $top_run design_1_wrapper.xsa]
    set f [open [file join $top_run HARDWARE_BUILD_COMPLETE] w]; puts $f "Hardware build completed; functional simulation and Linux driver validation remain pending."; close $f
    puts "MDC stream without DMA hardware build: $top_run"
    close_project
}
