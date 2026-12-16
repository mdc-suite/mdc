# KV260 MDC, AXI4-Stream without DMA.
if {[info exists ::env(MDC_BOARD)] && $::env(MDC_BOARD) ne "kv260"} {error "This profile is KV260 only"}
set clock 100
if {[info exists ::env(MDC_CLOCK_MHZ)]} {set clock $::env(MDC_CLOCK_MHZ)}
if {![regexp {^[0-9]+(\.[0-9]+)?$} $clock] || $clock <= 0 || $clock > 250} {error "Invalid MDC_CLOCK_MHZ"}
set clock [format %.6f [expr {double($clock)}]]
set board @BOARD@
if {[info exists ::env(MDC_BOARD_PART)]} {set board $::env(MDC_BOARD_PART)}
if {![regexp {^[A-Za-z0-9_.:-]+$} $board]} {error "Invalid board part"}
set mdc_spec [dict create schema_version 1 target [dict create name kv260 part @PART@ board_part $board] hardware_plan [dict create clock_mhz $clock control_base 0xA0010000 fifo_control_base 0xA0000000 fifo_data_base 0xA0020000 range_bytes 65536 fifo_depth 2048 stream_bits 64] profile mdc-frame-fifo-v1 workload [dict create samples @IN_TOKENS@ packed_words @IN_WORDS@ output_words @OUT_WORDS@ output_offset 262144 signature @SIGNATURE@]]
