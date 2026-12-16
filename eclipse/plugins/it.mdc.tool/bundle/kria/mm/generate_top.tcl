# Build a CPU-accessed local-memory accelerator. No DMA or DDR master.
source [file join [file dirname [info script]] mdc_common.tcl]
mdc::require_version
set target [dict get $mdc_spec target]
set plan [dict get $mdc_spec hardware_plan]
set board_name [dict get $target name]
set board [dict get $target board_part]
set package_dir [string trim [mdc::read_utf8 [file join $mdc::script_dir packaged_ip_${board_name}.path]]]
if {[string trim [mdc::read_utf8 [file join $package_dir build_spec.txt]]] ne $mdc_spec} {
    error "Packaged IP configuration differs; rerun generate_ip.tcl with the same environment"
}
mdc::one [get_board_parts -quiet $board] "installed board part $board"
set top_run [mdc::new_run_dir [file join $mdc::root build top $board_name]]
create_project mdc_mm_${board_name} [file join $top_run project] -part [dict get $target part]
set_property board_part $board [current_project]
set_property target_language Verilog [current_project]
set_property ip_repo_paths [list $package_dir] [current_project]
update_ip_catalog
foreach vlnv {xilinx.com:ip:axi_interconnect:2.1 xilinx.com:ip:proc_sys_reset:5.0 xilinx.com:ip:xlconstant:1.1 user.org:user:mm_accelerator:1.0} {mdc::require_ip $vlnv}
create_bd_design design_1
mdc::require_ip xilinx.com:ip:zynq_ultra_ps_e:3.5
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 ps
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} [get_bd_cells ps]
set_property -dict [list CONFIG.PSU__USE__M_AXI_GP0 1 CONFIG.PSU__USE__M_AXI_GP1 0 CONFIG.PSU__USE__M_AXI_GP2 0 CONFIG.PSU__USE__S_AXI_GP0 0 CONFIG.PSU__FPGA_PL0_ENABLE 1 CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ [dict get $plan clock_mhz]] [get_bd_cells ps]
set ps_master ps/M_AXI_HPM0_FPD
set ps_aclk ps/maxihpm0_fpd_aclk
set clk ps/pl_clk0
set rstn ps/pl_resetn0
set freq_property CONFIG.PSU__CRL_APB__PL0_REF_CTRL__ACT_FREQMHZ
create_bd_cell -type ip -vlnv user.org:user:mm_accelerator:1.0 accelerator
# Use AXI Interconnect, as in the original MDC ZedBoard block design.
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 fabric
set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI 2] [get_bd_cells fabric]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset
set_property -dict [list CONFIG.C_EXT_RESET_HIGH 0 CONFIG.C_AUX_RESET_HIGH 1] [get_bd_cells reset]
foreach {name value} {zero 0 one 1} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 $name
    set_property -dict [list CONFIG.CONST_WIDTH 1 CONFIG.CONST_VAL $value] [get_bd_cells $name]
}
mdc::wire $clk [list $ps_aclk fabric/ACLK fabric/S00_ACLK fabric/M00_ACLK fabric/M01_ACLK reset/slowest_sync_clk accelerator/s00_axi_aclk accelerator/s01_axi_aclk]
mdc::wire $rstn {reset/ext_reset_in}
mdc::wire zero/dout {reset/aux_reset_in reset/mb_debug_sys_rst}
mdc::wire one/dout {reset/dcm_locked}
mdc::wire reset/interconnect_aresetn {fabric/ARESETN fabric/S00_ARESETN fabric/M00_ARESETN fabric/M01_ARESETN}
mdc::wire reset/peripheral_aresetn {accelerator/s00_axi_aresetn accelerator/s01_axi_aresetn}
mdc::link $ps_master fabric/S00_AXI
mdc::link fabric/M00_AXI accelerator/s00_axi
mdc::link fabric/M01_AXI accelerator/s01_axi
set space [mdc::one [get_bd_addr_spaces -quiet ps/Data] "PS Data address space"]
foreach {bus block base range_bytes} [list s00_axi s00_axi_reg [dict get $plan control_base] [dict get $plan control_range_bytes] s01_axi s01_axi_mem [dict get $plan memory_base] [dict get $plan memory_range_bytes]] {
    set seg [mdc::one [get_bd_addr_segs -quiet accelerator/$bus/$block] "$bus/$block address segment"]
    assign_bd_address -offset $base -range $range_bytes -target_address_space $space $seg -force
}
validate_bd_design
foreach {bus bits} [list s00_axi [dict get $plan control_data_bits] s01_axi [dict get $plan memory_data_bits]] {
    set iface [mdc::ipin accelerator/$bus]
    if {"CONFIG.DATA_WIDTH" in [list_property $iface]} {
        set actual [get_property CONFIG.DATA_WIDTH $iface]
        if {$actual ne "$bits"} {error "$bus DATA_WIDTH=$actual; expected $bits"}
    } else {
        puts "WARNING: Cannot query propagated $bus width; verify $bits-bit data port in BD"
    }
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
    puts "MDC memory-mapped block design validated: $top_run"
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
    puts "MDC memory-mapped hardware build: $top_run"
    close_project
}
