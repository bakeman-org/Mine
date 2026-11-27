/* SPDX-License-Identifier: MIT */
#pragma once
#include <os/log.h>
typedef uint64_t os_activity_id_t;
typedef uint32_t os_activity_flag_t;
enum {
    OS_ACTIVITY_FLAG_DEFAULT = 0,
    OS_ACTIVITY_FLAG_DETACHED = 1,
    OS_ACTIVITY_FLAG_IF_NONE_PRESENT = 2,
};
struct os_activity_s;
#ifdef __OBJC__
@class OS_os_activity;
typedef OS_os_activity *os_activity_t;
#define MINE_OS_ACTIVITY_GLOBAL(value) ((__bridge os_activity_t)(void *)&(value))
#else
typedef struct os_activity_s *os_activity_t;
#define MINE_OS_ACTIVITY_GLOBAL(value) ((os_activity_t)&(value))
#endif
typedef struct os_activity_scope_state_s { uint64_t opaque[2]; } *os_activity_scope_state_t;
#ifdef __cplusplus
extern "C" {
#endif
extern struct os_activity_s _os_activity_none, _os_activity_current;
#define OS_ACTIVITY_NONE MINE_OS_ACTIVITY_GLOBAL(_os_activity_none)
#define OS_ACTIVITY_CURRENT MINE_OS_ACTIVITY_GLOBAL(_os_activity_current)
#define OS_ACTIVITY_NULL ((os_activity_t)0)
os_activity_t _os_activity_create(void *, const char *, os_activity_t, os_activity_flag_t) MINE_OS_LOG_RETAINED;
os_activity_id_t os_activity_get_identifier(os_activity_t, os_activity_id_t *);
void os_activity_scope_enter(os_activity_t, os_activity_scope_state_t);
void os_activity_scope_leave(os_activity_scope_state_t);
void os_activity_apply_f(os_activity_t, void *, void (*)(void *));
#if __BLOCKS__
void os_activity_apply(os_activity_t, void (^)(void));
#endif
void _os_activity_label_useraction(void *, const char *);
#ifdef __cplusplus
}
#endif
#if defined(__clang__) && !defined(__swift__)
#define os_activity_create(name,parent,flags) _os_activity_create(&__dso_handle,name,parent,flags)
#define os_activity_label_useraction(name) _os_activity_label_useraction(&__dso_handle, name)
#endif
