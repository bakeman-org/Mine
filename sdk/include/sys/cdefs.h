/* SPDX-License-Identifier: MIT */
#ifndef MINE_SYS_CDEFS_H
#define MINE_SYS_CDEFS_H
#ifdef __cplusplus
#define __BEGIN_DECLS extern "C" {
#define __END_DECLS }
#else
#define __BEGIN_DECLS
#define __END_DECLS
#endif
#define __unused __attribute__((unused))
#define __dead2 __attribute__((noreturn))
#define __printflike(format, first) __attribute__((format(printf, format, first)))
#define __DARWIN_UNIX03 1
#endif
