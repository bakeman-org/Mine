/* SPDX-License-Identifier: MIT -- real own logger/signpost backend bridge. */
#pragma once
#include <os/log.h>
#include <os/signpost.h>
void *_swift_os_log_return_address(void);
void _swift_os_log(const void *,const void *,os_log_t,os_log_type_t,const char *,va_list);
void mine_os_log_record_message(os_log_t, os_log_type_t, const char *);
void _swift_os_signpost(const void *,const void *,os_log_t,os_signpost_type_t,const char *,uint64_t);
void _swift_os_signpost_with_format(const void *,const void *,os_log_t,os_signpost_type_t,const char *,uint64_t,const char *,va_list);
os_log_t _Nonnull _swift_os_log_disabled(void);
os_log_t _Nonnull _swift_os_log_default(void);
uint64_t _swift_os_signpost_id_exclusive(void);
uint64_t _swift_os_signpost_id_invalid(void);
uint64_t _swift_os_signpost_id_null(void);
const char *_swift_os_signpost_points_of_interest(void);
