# Full-frame MDC profile for the supplied local-memory TIL.
# Target the K26 for this full-frame MDC configuration.
set mdc_target kv260
if {[info exists ::env(MDC_BOARD)]} {set mdc_target $::env(MDC_BOARD)}
set mdc_clock 100
if {[info exists ::env(MDC_CLOCK_MHZ)]} {set mdc_clock $::env(MDC_CLOCK_MHZ)}
if {![regexp {^[0-9]+(\.[0-9]+)?$} $mdc_clock] || $mdc_clock <= 0 || $mdc_clock > 250} {
    error "MDC_CLOCK_MHZ must be a positive numeric frequency <= 250 MHz"
}
# Canonicalize for JSON numeric syntax and stable build configuration.
set mdc_clock [format %.6f [expr {double($mdc_clock)}]]
switch -- $mdc_target {
    kv260 {
        set part @PART@
        set board @BOARD@
        set control_base 0xA0010000
        set memory_base 0xA0080000
        set cdma_base 0xA0020000
    }
    default {error "The full-frame MDC profile is KV260 only"}
}
if {[info exists ::env(MDC_BOARD_PART)]} {set board $::env(MDC_BOARD_PART)}
if {![regexp {^[A-Za-z0-9_.:-]+$} $board]} {error "Invalid board part name"}
set mdc_spec [dict create schema_version 1 \
    target [dict create name $mdc_target part $part board_part $board] \
    hardware_plan [dict create clock_mhz $mdc_clock control_base $control_base memory_base $memory_base \
        control_range_bytes 65536 memory_range_bytes 524288 control_addr_bits 16 memory_addr_bits 19 \
        control_data_bits 32 memory_data_bits 64 \
        cdma_base $cdma_base cdma_range_bytes 65536 cdma_data_bits 64 hpc_data_bits 128 ddr_range_bytes 2147483648] \
    workload [dict create samples @IN_TOKENS@ packed_words @IN_WORDS@ output_words @OUT_WORDS@ output_offset 262144 signature @SIGNATURE@] \
    profile mdc-local-memory-axi64-cdma]
