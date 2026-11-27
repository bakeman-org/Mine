/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/cdefs.h>
#if defined(__x86_64__)
#define _JBLEN 37
#elif defined(__arm64__)
#define _JBLEN 48
#else
#error Unsupported Darwin jump buffer ABI
#endif
typedef int jmp_buf[_JBLEN];
typedef int sigjmp_buf[_JBLEN+1];
__BEGIN_DECLS
int setjmp(jmp_buf) __attribute__((returns_twice));
int _setjmp(jmp_buf) __attribute__((returns_twice));
int sigsetjmp(sigjmp_buf,int) __attribute__((returns_twice));
void longjmp(jmp_buf,int) __attribute__((noreturn));
void _longjmp(jmp_buf,int) __attribute__((noreturn));
void siglongjmp(sigjmp_buf,int) __attribute__((noreturn));
__END_DECLS
