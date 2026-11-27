/* SPDX-License-Identifier: MIT -- Darwin utime ABI. */
#pragma once
#include <time.h>
struct utimbuf {
    time_t actime, modtime;
};
#ifdef __cplusplus
extern "C" {
#endif
int utime(const char *, const struct utimbuf *);
#ifdef __cplusplus
}
#endif
