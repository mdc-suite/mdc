/* SPDX-License-Identifier: GPL-2.0 WITH Linux-syscall-note */
#ifndef MDC_UAPI_H
#define MDC_UAPI_H
#include <linux/types.h>
#include <linux/ioctl.h>
#define MDC_ABI_VERSION 8u
/* Logical directions retained for compatibility with the file parser. */
#define MDC_MM2S 1u
#define MDC_S2MM 0u
struct mdc_info { __u32 abi, channels, buffer_bytes, output_ports; };
struct mdc_buffer { __aligned_u64 data; __u32 length, reserved; };
struct mdc_wait_result { __u32 timeout_ms, status; };
#define MDC_GET_INFO _IOR('M', 0x40, struct mdc_info)
#define MDC_LOAD     _IOW('M', 0x50, struct mdc_buffer)
#define MDC_START    _IOW('M', 0x51, __u32)
#define MDC_WAIT     _IOWR('M', 0x52, struct mdc_wait_result)
#define MDC_FETCH    _IOW('M', 0x53, struct mdc_buffer)
#endif
