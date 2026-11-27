/* SPDX-License-Identifier: MIT */
#ifndef MINE_SYSLOG_H
#define MINE_SYSLOG_H
#include <stdarg.h>
#define LOG_EMERG 0
#define LOG_ALERT 1
#define LOG_CRIT 2
#define LOG_ERR 3
#define LOG_WARNING 4
#define LOG_NOTICE 5
#define LOG_INFO 6
#define LOG_DEBUG 7
#ifdef __cplusplus
extern "C" {
#endif
void syslog(int, const char *, ...);
void vsyslog(int, const char *, va_list);
#ifdef __cplusplus
}
#endif
#endif
