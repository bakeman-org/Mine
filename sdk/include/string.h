/* SPDX-License-Identifier: MIT */
#ifndef MINE_STRING_H
#define MINE_STRING_H
#include <mine/system.h>
#include <strings.h>
#ifdef __cplusplus
extern "C" {
#endif
void bzero(void *, size_t);
size_t strnlen(const char *, size_t);
char *stpcpy(char *, const char *);
char *strtok(char *, const char *);
char *strtok_r(char *, const char *, char **);
char *strcpy(char *, const char *);
char *strncpy(char *, const char *, size_t);
size_t strlcpy(char *, const char *, size_t);
size_t strlcat(char *, const char *, size_t);
char *strchr(const char *, int);
char *strdup(const char *);
char *strndup(const char *, size_t);
void *memchr(const void *, int, size_t);
void *memmem(const void *, size_t, const void *, size_t);
char *strcat(char *, const char *);
char *strncat(char *, const char *, size_t);
int strncmp(const char *, const char *, size_t);
char *strrchr(const char *, int);
char *strstr(const char *, const char *);
char *strnstr(const char *, const char *, size_t);
char *strsep(char **, const char *);
char *strcasestr(const char *, const char *);
void memset_pattern4(void *, const void *, size_t);
void memset_pattern8(void *, const void *, size_t);
void memset_pattern16(void *, const void *, size_t);
char *strpbrk(const char *, const char *);
size_t strspn(const char *, const char *);
size_t strcspn(const char *, const char *);
int strcoll(const char *, const char *);
size_t strxfrm(char *, const char *, size_t);
char *strerror(int);
int strerror_r(int, char *, size_t);
#ifdef __cplusplus
}
#endif
#endif
