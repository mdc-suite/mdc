source [file join [file dirname [info script]] mdc_common.tcl]
set fp [open [file join $root build packaged_ip.path] r]
set ipdir [string trim [read $fp]]
close $fp
if {![file isfile [file join $ipdir component.xml]]} {error "Run generate_ip.tcl first"}
set run [file join $root build top "run-[clock seconds]-[pid]"]
file mkdir $run
foreach dir [list $root $ipdir] {
    set fd [open [file join $dir accelerator.json] r]
    lappend checks [read $fd]
    close $fd
}
if {[lindex $checks end] ne [lindex $checks end-1]} {error "Repackage direct DDR IP"}
file copy [file join $root accelerator.json] $run
create_project mdc_mmap_kv260 [file join $run project] -part $part
set_property board_part $board [current_project]
set_property ip_repo_paths [list [file dirname $ipdir]] [current_project]
update_ip_catalog
create_bd_design design_1
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 ps
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} [get_bd_cells ps]
set_property -dict {CONFIG.PSU__USE__M_AXI_GP0 1 CONFIG.PSU__USE__M_AXI_GP1 0 CONFIG.PSU__USE__M_AXI_GP2 0 CONFIG.PSU__USE__S_AXI_GP0 1 CONFIG.PSU__SAXIGP0__DATA_WIDTH 128 CONFIG.PSU__FPGA_PL0_ENABLE 1 CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ 100} [get_bd_cells ps]
create_bd_cell -type ip -vlnv research.local:mdc:mdc_direct:1.0 accel
foreach {name n} {control 1 memory 2} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 $name
    set_property -dict [list CONFIG.NUM_SI $n CONFIG.NUM_MI 1] [get_bd_cells $name]
}
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset
set_property -dict {CONFIG.C_EXT_RESET_HIGH 0 CONFIG.C_AUX_RESET_HIGH 1} [get_bd_cells reset]
foreach {name value} {zero 0 one 1} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 $name
    set_property -dict [list CONFIG.CONST_WIDTH 1 CONFIG.CONST_VAL $value] [get_bd_cells $name]
}
wirepins ps/pl_clk0 ps/maxihpm0_fpd_aclk ps/saxihpc0_fpd_aclk control/aclk memory/aclk reset/slowest_sync_clk accel/ap_clk
wirepins ps/pl_resetn0 reset/ext_reset_in
wirepins zero/dout reset/aux_reset_in reset/mb_debug_sys_rst
wirepins one/dout reset/dcm_locked
wirepins reset/interconnect_aresetn control/aresetn memory/aresetn
wirepins reset/peripheral_aresetn accel/ap_rst_n
joinifs ps/M_AXI_HPM0_FPD control/S00_AXI
joinifs control/M00_AXI accel/s_axi_control
joinifs accel/m_axi_gmem_arg0 memory/S00_AXI
joinifs accel/m_axi_gmem_arg1 memory/S01_AXI
joinifs memory/M00_AXI ps/S_AXI_HPC0_FPD
assign_bd_address -offset 0xA0010000 -range 64K -target_address_space [one [get_bd_addr_spaces ps/Data] ps/Data] [one [get_bd_addr_segs accel/s_axi_control/Reg] control_segment]
# The hardware maps low and high DDR. The frame driver uses low DDR.
foreach master {m_axi_gmem_arg0 m_axi_gmem_arg1} {
    set space [one [get_bd_addr_spaces accel/$master] $master]
    foreach {d base span} {HPC0_DDR_LOW 0x0000000000 0x80000000 HPC0_DDR_HIGH 0x0800000000 0x0800000000} {
        set seg [one [get_bd_addr_segs -quiet ps/SAXIGP0/$d] $d]
        assign_bd_address -offset $base -range $span -target_address_space $space $seg
    }
}
validate_bd_design
if {[get_property CONFIG.PSU__SAXIGP0__DATA_WIDTH [get_bd_cells ps]] ne "128"} {error "HPC0 must be 128 bits"}
foreach {pin expected} {ps/S_AXI_HPC0_FPD 128 accel/m_axi_gmem_arg0 64 accel/m_axi_gmem_arg1 64 accel/s_axi_control 32} {
    set intf [one [get_bd_intf_pins -quiet $pin] $pin]
    if {"CONFIG.DATA_WIDTH" in [list_property $intf]} {
        set actual [get_property CONFIG.DATA_WIDTH $intf]
        if {$actual ne "$expected"} {error "$pin expected $expected-bit data width; got $actual"}
        puts "AXI width checked: $pin = $actual"
    } else {puts "WARNING: Verify $pin is $expected bits in the BD"}
}
save_bd_design
write_bd_tcl -force [file join $run design_1.tcl]
set fp [open [file join $run address_map.txt] w]
foreach space [get_bd_addr_spaces] {
    foreach seg [get_bd_addr_segs -of_objects $space] {
        puts $fp "$space $seg [get_property OFFSET $seg] [get_property RANGE $seg]"
    }
}
close $fp
if {($argc==1 && [lindex $argv 0] eq "bd") || ([info exists ::env(MDC_BD_ONLY)] && $::env(MDC_BD_ONLY) eq "1")} {puts "BD validated: $run"; close_project; return}
set bd [one [get_files */design_1.bd] design_1.bd]
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top design_1_wrapper [current_fileset]
update_compile_order -fileset sources_1
set jobs 4
if {[info exists ::env(MDC_JOBS)]} {set jobs $::env(MDC_JOBS)}
if {![string is integer -strict $jobs] || $jobs<1} {error "MDC_JOBS must be positive"}
launch_runs synth_1 -jobs $jobs
completed synth_1
launch_runs impl_1 -to_step write_bitstream -jobs $jobs
completed impl_1
open_run impl_1
report_timing_summary -file [file join $run timing_summary.rpt]
report_utilization -hierarchical -file [file join $run utilization_hierarchical_postroute.rpt]
report_drc -file [file join $run drc.rpt]
foreach t {max min} {
    set paths [get_timing_paths -delay_type $t -max_paths 1]
    if {![llength $paths] || [get_property SLACK [lindex $paths 0]] < 0} {error "Missing/failing $t timing: $run"}
}
file copy [file join [get_property DIRECTORY [get_runs impl_1]] design_1_wrapper.bit] [file join $run mdc_direct.bit]
write_hw_platform -fixed -include_bit -force -file [file join $run mdc_direct.xsa]
puts "Memory-mapped bitstream: $run/mdc_direct.bit"
close_project
