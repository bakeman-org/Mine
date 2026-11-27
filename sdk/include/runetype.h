/* SPDX-License-Identifier: MIT -- Darwin public rune table layout. */
#ifndef MINE_RUNETYPE_H
#define MINE_RUNETYPE_H
#include <stddef.h>
#include <stdint.h>
#define _CACHED_RUNES 256
typedef struct {
    int __min, __max, __map;
    uint32_t *__types;
} _RuneEntry;
typedef struct {
    int __nranges;
    _RuneEntry *__ranges;
} _RuneRange;
typedef struct {
    char __name[14];
    uint32_t __mask;
} _RuneCharClass;
typedef struct {
    char __magic[8], __encoding[32];
    int (*__sgetrune)(const char *, size_t, const char **);
    int (*__sputrune)(int, char *, size_t, char **);
    int __invalid_rune;
    uint32_t __runetype[256];
    int __maplower[256], __mapupper[256];
    _RuneRange __runetype_ext, __maplower_ext, __mapupper_ext;
    void *__variable;
    int __variable_len, __ncharclasses;
    _RuneCharClass *__charclasses;
} _RuneLocale;
#ifdef __cplusplus
extern "C" {
#endif
extern _RuneLocale _DefaultRuneLocale;
extern _RuneLocale *_CurrentRuneLocale;
#ifdef __cplusplus
}
#endif
#endif
