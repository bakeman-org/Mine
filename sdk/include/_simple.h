/* SPDX-License-Identifier: MIT */
#ifndef MINE_SIMPLE_H
#define MINE_SIMPLE_H
#define ASL_LEVEL_EMERG 0
#define ASL_LEVEL_ALERT 1
#define ASL_LEVEL_CRIT 2
#define ASL_LEVEL_ERR 3
#define ASL_LEVEL_WARNING 4
#define ASL_LEVEL_NOTICE 5
#define ASL_LEVEL_INFO 6
#define ASL_LEVEL_DEBUG 7
#ifdef __cplusplus
extern "C" {
#endif
void _simple_asl_log(int, const char *, const char *);
#ifdef __cplusplus
}
#endif
#endif
