/* SPDX-License-Identifier: MIT */
#ifndef MDC_USER_H
#define MDC_USER_H
#include <stdint.h>
#include <sys/ioctl.h>
#include "mdc_uapi.h"
static inline int mdc_load(int fd, const void *input, uint32_t bytes)
{ struct mdc_buffer b = { .data=(uintptr_t)input, .length=bytes }; return ioctl(fd, MDC_LOAD, &b); }
static inline int mdc_start(int fd, uint32_t mode)
{ return ioctl(fd, MDC_START, &mode); }
static inline int mdc_wait(int fd, uint32_t timeout_ms, uint32_t *status)
{ struct mdc_wait_result w = { .timeout_ms=timeout_ms }; int rc=ioctl(fd, MDC_WAIT, &w); if(status)*status=w.status; return rc; }
static inline int mdc_fetch(int fd, void *output, uint32_t bytes)
{ struct mdc_buffer b = { .data=(uintptr_t)output, .length=bytes }; return ioctl(fd, MDC_FETCH, &b); }
#endif
