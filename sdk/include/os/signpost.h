/* SPDX-License-Identifier: MIT -- real stderr event backend signpost value surface. */
#pragma once
#include <os/log.h>
typedef uint8_t os_signpost_type_t __attribute__((swift_wrapper(enum),swift_name("OSSignpostType")));
typedef uint64_t os_signpost_id_t;
static const os_signpost_type_t __OS_SIGNPOST_EVENT=0,__OS_SIGNPOST_INTERVAL_BEGIN=1,__OS_SIGNPOST_INTERVAL_END=2;
#ifdef __cplusplus
extern "C" {
#endif
os_signpost_id_t os_signpost_id_generate(os_log_t);
os_signpost_id_t os_signpost_id_make_with_pointer(os_log_t,const void *);
bool os_signpost_enabled(os_log_t);
os_signpost_id_t __os_signpost_id_generate(os_log_t);
os_signpost_id_t __os_signpost_id_make_with_pointer(os_log_t,const void *);
bool __os_signpost_enabled(os_log_t);
void _os_signpost_emit_with_name_impl(void *,os_log_t,os_signpost_type_t,os_signpost_id_t,
                                      const char *,const char *,uint8_t *,uint32_t);
#ifdef __cplusplus
}
#endif
#ifndef __swift__
#define OS_SIGNPOST_EVENT __OS_SIGNPOST_EVENT
#define OS_SIGNPOST_INTERVAL_BEGIN __OS_SIGNPOST_INTERVAL_BEGIN
#define OS_SIGNPOST_INTERVAL_END __OS_SIGNPOST_INTERVAL_END
#define OS_SIGNPOST_ID_NULL UINT64_C(0)
#define OS_SIGNPOST_ID_INVALID UINT64_MAX
#define OS_SIGNPOST_ID_EXCLUSIVE UINT64_C(0xEEEEB0B5B2B2EEEE)
#define OS_LOG_CATEGORY_POINTS_OF_INTEREST "PointsOfInterest"
#if defined(__clang__)
#define MINE_OS_SIGNPOST_CALL(log, type, id, name, format, ...) do { \
    os_log_t mine_log = (log); \
    os_signpost_id_t mine_id = (id); \
    if (mine_id != OS_SIGNPOST_ID_NULL && mine_id != OS_SIGNPOST_ID_INVALID && os_signpost_enabled(mine_log)) { \
        uint8_t mine_payload[__builtin_os_log_format_buffer_size(format, ##__VA_ARGS__)]; \
        __builtin_os_log_format(mine_payload, format, ##__VA_ARGS__); \
        _os_signpost_emit_with_name_impl(&__dso_handle, mine_log, type, mine_id, name, \
                                          format, mine_payload, sizeof(mine_payload)); \
    } \
} while (0)
#define os_signpost_emit_with_type(log, type, id, name, ...) MINE_OS_SIGNPOST_CALL(log, type, id, name, "" __VA_ARGS__)
#define os_signpost_event_emit(log, id, name, ...) os_signpost_emit_with_type(log, OS_SIGNPOST_EVENT, id, name, ##__VA_ARGS__)
#define os_signpost_interval_begin(log, id, name, ...) os_signpost_emit_with_type(log, OS_SIGNPOST_INTERVAL_BEGIN, id, name, ##__VA_ARGS__)
#define os_signpost_interval_end(log, id, name, ...) os_signpost_emit_with_type(log, OS_SIGNPOST_INTERVAL_END, id, name, ##__VA_ARGS__)
#endif
#endif
