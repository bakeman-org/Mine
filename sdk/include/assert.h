/* SPDX-License-Identifier: MIT */
#ifndef MINE_ASSERT_H
#define MINE_ASSERT_H
#ifdef __cplusplus
extern "C" {
#endif
__attribute__((noreturn)) void __assert_rtn(const char *, const char *, int, const char *);
#ifdef __cplusplus
}
#endif
#endif
#undef assert
#ifdef NDEBUG
#define assert(value) ((void)0)
#else
#define assert(value) ((value) ? (void)0 : __assert_rtn(__func__, __FILE__, __LINE__, #value))
#endif
