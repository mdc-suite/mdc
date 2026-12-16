# Build a CDMA-fed local-memory accelerator. CPU accesses only AXI-Lite control.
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
create_project mdc_mm_cdma_${board_name} [file join $top_run project] -part [dict get $target part]
set_property board_part $board [current_project]
set_property target_language Verilog [current_project]
set_property ip_repo_paths [list $package_dir] [current_project]
update_ip_catalog
foreach vlnv {xilinx.com:ip:axi_interconnect:2.1 xilinx.com:ip:proc_sys_reset:5.0 xilinx.com:ip:xlconstant:1.1 user.org:user:mm_accelerator:1.0} {mdc::require_ip $vlnv}
create_bd_design design_1
mdc::require_ip xilinx.com:ip:zynq_ultra_ps_e:3.5
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 ps
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} [get_bd_cells ps]
set_property -dict [list CONFIG.PSU__USE__M_AXI_GP0 1 CONFIG.PSU__USE__M_AXI_GP1 0 CONFIG.PSU__USE__M_AXI_GP2 0 CONFIG.PSU__USE__S_AXI_GP0 1 CONFIG.PSU__SAXIGP0__DATA_WIDTH [dict get $plan hpc_data_bits] CONFIG.PSU__FPGA_PL0_ENABLE 1 CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ [dict get $plan clock_mhz]] [get_bd_cells ps]
set ps_master ps/M_AXI_HPM0_FPD
set ps_aclk ps/maxihpm0_fpd_aclk
set clk ps/pl_clk0
set rstn ps/pl_resetn0
set freq_property CONFIG.PSU__CRL_APB__PL0_REF_CTRL__ACT_FREQMHZ
create_bd_cell -type ip -vlnv user.org:user:mm_accelerator:1.0 accelerator
# Separate control and DMA fabrics: no unintended PS HPM -> PS HPC path.
set cdma_defs [get_ipdefs -all -quiet xilinx.com:ip:axi_cdma:*]
if {[llength $cdma_defs] == 0} {error "AXI CDMA IP unavailable"}
set cdma_vlnv [lindex [lsort -dictionary [get_property VLNV $cdma_defs]] end]
create_bd_cell -type ip -vlnv $cdma_vlnv cdma
set_property -dict [list CONFIG.C_ADDR_WIDTH 32 CONFIG.C_M_AXI_DATA_WIDTH [dict get $plan cdma_data_bits]     CONFIG.C_M_AXI_MAX_BURST_LEN 64 CONFIG.C_INCLUDE_SG 0 CONFIG.C_INCLUDE_DRE 0     CONFIG.C_USE_DATAMOVER_LITE 0 CONFIG.C_AXI_LITE_IS_ASYNC 0] [get_bd_cells cdma]
foreach x {host_fabric dma_fabric} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 $x
    set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI 2] [get_bd_cells $x]
}
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset
set_property -dict [list CONFIG.C_EXT_RESET_HIGH 0 CONFIG.C_AUX_RESET_HIGH 1] [get_bd_cells reset]
foreach {name value} {zero 0 one 1} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 $name
    set_property -dict [list CONFIG.CONST_WIDTH 1 CONFIG.CONST_VAL $value] [get_bd_cells $name]
}
mdc::wire $clk [list $ps_aclk ps/saxihpc0_fpd_aclk cdma/s_axi_lite_aclk cdma/m_axi_aclk     reset/slowest_sync_clk accelerator/s00_axi_aclk accelerator/s01_axi_aclk]
mdc::wire $rstn {reset/ext_reset_in}
mdc::wire zero/dout {reset/aux_reset_in reset/mb_debug_sys_rst}
mdc::wire one/dout {reset/dcm_locked}
foreach x {host_fabric dma_fabric} {
    mdc::wire $clk [list $x/ACLK $x/S00_ACLK $x/M00_ACLK $x/M01_ACLK]
    mdc::wire reset/interconnect_aresetn [list $x/ARESETN $x/S00_ARESETN $x/M00_ARESETN $x/M01_ARESETN]
}
mdc::wire reset/peripheral_aresetn {accelerator/s00_axi_aresetn accelerator/s01_axi_aresetn cdma/s_axi_lite_aresetn}
mdc::link $ps_master host_fabric/S00_AXI
mdc::link host_fabric/M00_AXI accelerator/s00_axi
mdc::link host_fabric/M01_AXI cdma/S_AXI_LITE
mdc::link cdma/M_AXI dma_fabric/S00_AXI
mdc::link dma_fabric/M00_AXI accelerator/s01_axi
mdc::link dma_fabric/M01_AXI ps/S_AXI_HPC0_FPD
set cpu_space [mdc::one [get_bd_addr_spaces -quiet ps/Data] "PS Data address space"]
set dma_space [mdc::one [get_bd_addr_spaces -quiet cdma/Data] "CDMA Data address space"]
set ctl [mdc::one [get_bd_addr_segs -quiet accelerator/s00_axi/s00_axi_reg] "MDC control segment"]
set cdma_ctl [mdc::one [get_bd_addr_segs -quiet -of_objects [mdc::ipin cdma/S_AXI_LITE]] "CDMA control segment"]
set ram [mdc::one [get_bd_addr_segs -quiet accelerator/s01_axi/s01_axi_mem] "MDC local RAM segment"]
set ddr [mdc::one [get_bd_addr_segs -quiet ps/SAXIGP0/HPC0_DDR_LOW] "HPC0 low DDR segment"]
foreach {space segment base range} [list     $cpu_space $ctl [dict get $plan control_base] [dict get $plan control_range_bytes]     $cpu_space $cdma_ctl [dict get $plan cdma_base] [dict get $plan cdma_range_bytes]     $dma_space $ram [dict get $plan memory_base] [dict get $plan memory_range_bytes]     $dma_space $ddr 0x00000000 [dict get $plan ddr_range_bytes]] {
    assign_bd_address -offset $base -range $range -target_address_space $space $segment -force
}
validate_bd_design
foreach {bus bits} [list accelerator/s00_axi 32 cdma/S_AXI_LITE 32 accelerator/s01_axi     [dict get $plan memory_data_bits] cdma/M_AXI [dict get $plan cdma_data_bits] ps/S_AXI_HPC0_FPD [dict get $plan hpc_data_bits]] {
    set iface [mdc::ipin $bus]
    if {"CONFIG.DATA_WIDTH" ni [list_property $iface]} {error "Cannot verify width of $bus"}
    set actual [get_property CONFIG.DATA_WIDTH $iface]
    if {$actual ne "$bits"} {error "$bus DATA_WIDTH=$actual; expected $bits"}
    puts "$bus DATA_WIDTH=$actual"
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
    puts "MDC memory-mapped CDMA block design validated: $top_run"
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
    puts "MDC memory-mapped CDMA hardware build: $top_run"
    close_project
}
