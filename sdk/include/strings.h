/* SPDX-License-Identifier: MIT */
#ifndef MINE_STRINGS_H
#define MINE_STRINGS_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
void bzero(void *, size_t);
void bcopy(const void *, void *, size_t);
int fls(int);
int flsl(long);
int strcasecmp(const char *, const char *);
int strncasecmp(const char *, const char *, size_t);
char *index(const char *, int);
#ifdef __cplusplus
}
#endif
#endif
