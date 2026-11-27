/* SPDX-License-Identifier: MIT */
#ifndef MINE_SYS_TIME_H
#define MINE_SYS_TIME_H
#include <time.h>
typedef int suseconds_t;
struct timeval {
    time_t tv_sec;
    int tv_usec;
};
#ifdef __cplusplus
extern "C" {
#endif
int gettimeofday(struct timeval *, void *);
int utimes(const char *, const struct timeval[2]);
int futimes(int, const struct timeval[2]);
#ifdef __cplusplus
}
#endif
#endif
