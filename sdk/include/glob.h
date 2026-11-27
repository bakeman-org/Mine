/* SPDX-License-Identifier: MIT */
#pragma once
#include <mine/glob_abi.h>
#include <sys/cdefs.h>
typedef struct mine_glob glob_t;
#define GLOB_APPEND 1
#define GLOB_DOOFFS 2
#define GLOB_ERR 4
#define GLOB_MARK 8
#define GLOB_NOCHECK 0x10
#define GLOB_NOSORT 0x20
#define GLOB_ALTDIRFUNC 0x40
#define GLOB_BRACE 0x80
#define GLOB_MAGCHAR 0x100
#define GLOB_NOMAGIC 0x200
#define GLOB_TILDE 0x800
#define GLOB_NOESCAPE 0x2000
#define GLOB_NOSPACE (-1)
#define GLOB_ABORTED (-2)
#define GLOB_NOMATCH (-3)
#define GLOB_NOSYS (-4)
__BEGIN_DECLS
int glob(const char *, int, int (*)(const char *, int), glob_t *) __asm("_glob$INODE64");
void globfree(glob_t *);
__END_DECLS
