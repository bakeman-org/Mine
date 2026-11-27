/* SPDX-License-Identifier: MIT -- Darwin floating-point environment ABI. */
#ifndef MINE_FENV_H
#define MINE_FENV_H
#include <stdint.h>

#if defined(__arm64__)
typedef struct {
    uint64_t __fpsr, __fpcr;
} fenv_t;

#define FE_INVALID 0x01
#define FE_DIVBYZERO 0x02
#define FE_OVERFLOW 0x04
#define FE_UNDERFLOW 0x08
#define FE_INEXACT 0x10
#define FE_FLUSHTOZERO 0x80
#define FE_ALL_EXCEPT 0x9f
#define FE_TONEAREST 0x00000000
#define FE_UPWARD 0x00400000
#define FE_DOWNWARD 0x00800000
#define FE_TOWARDZERO 0x00c00000
enum {
    __fpcr_trap_invalid = 1 << 8,
    __fpcr_trap_divbyzero = 1 << 9,
    __fpcr_trap_overflow = 1 << 10,
    __fpcr_trap_underflow = 1 << 11,
    __fpcr_trap_inexact = 1 << 12,
    __fpcr_trap_denormal = 1 << 15,
    __fpcr_flush_to_zero = 1 << 24,
};
#else
typedef struct {
    uint16_t __control, __status;
    uint32_t __mxcsr;
    char __reserved[8];
} fenv_t;
#define FE_INVALID 0x01
#define FE_DIVBYZERO 0x04
#define FE_OVERFLOW 0x08
#define FE_UNDERFLOW 0x10
#define FE_INEXACT 0x20
#define FE_ALL_EXCEPT 0x3d
#define FE_TONEAREST 0x0000
#define FE_DOWNWARD 0x0400
#define FE_UPWARD 0x0800
#define FE_TOWARDZERO 0x0c00
#endif
typedef uint16_t fexcept_t;

#ifdef __cplusplus
extern "C" {
#endif
extern const fenv_t _FE_DFL_ENV;
#define FE_DFL_ENV (&_FE_DFL_ENV)
#if defined(__arm64__)
extern const fenv_t _FE_DFL_DISABLE_DENORMS_ENV;
#define FE_DFL_DISABLE_DENORMS_ENV (&_FE_DFL_DISABLE_DENORMS_ENV)
#else
extern const fenv_t _FE_DFL_DISABLE_SSE_DENORMS_ENV;
#define FE_DFL_DISABLE_SSE_DENORMS_ENV (&_FE_DFL_DISABLE_SSE_DENORMS_ENV)
#endif
int feclearexcept(int);
int fegetexceptflag(fexcept_t *, int);
int fesetexceptflag(const fexcept_t *, int);
int feraiseexcept(int);
int fetestexcept(int);
int fegetround(void);
int fesetround(int);
int fegetenv(fenv_t *);
int feholdexcept(fenv_t *);
int fesetenv(const fenv_t *);
int feupdateenv(const fenv_t *);
#ifdef __cplusplus
}
#endif
#endif
