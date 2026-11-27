/* SPDX-License-Identifier: MIT -- Mine stderr logging backend for Compute platform API. */
#pragma once
#include <TargetConditionals.h>
#include <platform/base.h>
PLATFORM_EXTERN_C_BEGIN
typedef struct MineComputeLog *platform_log_t;
PLATFORM_EXPORT platform_log_t platform_log_create(const char *subsystem,const char *category);
PLATFORM_EXPORT void mine_compute_log(platform_log_t log,const char *level,const char *format,...);
#define platform_log_info(log,format,...) mine_compute_log(log,"info",format,##__VA_ARGS__)
#define platform_log_error(log,format,...) mine_compute_log(log,"error",format,##__VA_ARGS__)
#define platform_log_fault(log,format,...) mine_compute_log(log,"fault",format,##__VA_ARGS__)
PLATFORM_EXTERN_C_END
