/* SPDX-License-Identifier: MIT */
#ifndef MINE_CRT_EXTERNS_H
#define MINE_CRT_EXTERNS_H
struct mach_header;
#ifdef __cplusplus
extern "C" {
#endif
struct mach_header *_NSGetMachExecuteHeader(void);
int *_NSGetArgc(void);
char ***_NSGetArgv(void);
char ***_NSGetEnviron(void);
char **_NSGetProgname(void);
#ifdef __cplusplus
}
#endif
#endif
