/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

#define CLONE_NOFOLLOW 0x0001
#define CLONE_NOOWNERCOPY 0x0002
#define CLONE_ACL 0x0004
#ifdef __cplusplus
extern "C" {
#endif
int clonefile(const char *, const char *, uint32_t);
int clonefileat(int, const char *, int, const char *, uint32_t);
int fclonefileat(int, int, const char *, uint32_t);
#ifdef __cplusplus
}
#endif
