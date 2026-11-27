/* SPDX-License-Identifier: MIT -- Darwin/BSD public spelling missing from Mine SDK. */
#pragma once
typedef unsigned int uint;
#ifndef alloca
#define alloca(size) __builtin_alloca(size)
#endif

#ifdef __cplusplus
extern "C" {
#endif
void mine_compute_perror(const char *prefix);
#ifdef __cplusplus
}
#endif
#define perror mine_compute_perror
#include <arpa/inet.h>
#include <sys/select.h>
#ifndef SO_NOSIGPIPE
#define SO_NOSIGPIPE 0x1022
#endif
