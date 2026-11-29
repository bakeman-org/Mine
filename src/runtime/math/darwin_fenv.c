/* SPDX-License-Identifier: MIT
 * Darwin's public 16-byte environment over the locked BSD-2-Clause OpenLibm
 * 32-byte x87/SSE backend. The vendor header retains its original license.
 */
#define fenv_t mine_openlibm_fenv_t
#define fexcept_t mine_openlibm_fexcept_t
#define fegetenv mine_openlibm_fegetenv
#define feholdexcept mine_openlibm_feholdexcept
#define fesetenv mine_openlibm_fesetenv
#define feupdateenv mine_openlibm_feupdateenv
#define feclearexcept mine_openlibm_feclearexcept
#define fegetexceptflag mine_openlibm_fegetexceptflag
#define fesetexceptflag mine_openlibm_fesetexceptflag
#define feraiseexcept mine_openlibm_feraiseexcept
#define fetestexcept mine_openlibm_fetestexcept
#define fegetround mine_openlibm_fegetround
#define fesetround mine_openlibm_fesetround
#include <openlibm_fenv.h>
#undef fenv_t
#undef fexcept_t
#undef fegetenv
#undef feholdexcept
#undef fesetenv
#undef feupdateenv
#undef feclearexcept
#undef fegetexceptflag
#undef fesetexceptflag
#undef feraiseexcept
#undef fetestexcept
#undef fegetround
#undef fesetround
#undef FE_INVALID
#undef FE_DENORMAL
#undef FE_DIVBYZERO
#undef FE_OVERFLOW
#undef FE_UNDERFLOW
#undef FE_INEXACT
#undef FE_ALL_EXCEPT
#undef FE_TONEAREST
#undef FE_DOWNWARD
#undef FE_UPWARD
#undef FE_TOWARDZERO
#undef FE_DFL_ENV
#include <fenv.h>
#include <stddef.h>

_Static_assert(sizeof(fenv_t) == 16 && offsetof(fenv_t, __mxcsr) == 4, "Darwin fenv ABI");
_Static_assert(sizeof(mine_openlibm_fenv_t) == 32 &&
               offsetof(mine_openlibm_fenv_t, __mxcsr) == 28, "OpenLibm private fenv ABI");

/* Exact public data values independently read from the authorized native cache. */
const fenv_t _FE_DFL_ENV = {0x037f, 0, 0x1f80, {0}};
const fenv_t _FE_DFL_DISABLE_SSE_DENORMS_ENV = {0x037f, 0, 0x9fc0, {0}};

static void pack(fenv_t *destination, const mine_openlibm_fenv_t *source) {
    *destination = (fenv_t){(uint16_t)source->__x87.__control,
                          (uint16_t)source->__x87.__status, source->__mxcsr, {0}};
}
static void unpack(mine_openlibm_fenv_t *destination, const fenv_t *source) {
    /* Darwin does not save x87 tags or instruction/data pointers. Preserve those
     * current backend fields instead of inventing an x87 register-stack image. */
    mine_openlibm_fegetenv(destination);
    destination->__x87.__control = (destination->__x87.__control & 0xffff0000u) | source->__control;
    destination->__x87.__status = (destination->__x87.__status & 0xffff0000u) | source->__status;
    destination->__mxcsr = source->__mxcsr;
}
int fegetenv(fenv_t *environment) {
    mine_openlibm_fenv_t backend;
    int result = mine_openlibm_fegetenv(&backend);
    pack(environment, &backend);
    return result;
}
int feholdexcept(fenv_t *environment) {
    mine_openlibm_fenv_t backend;
    int result = mine_openlibm_feholdexcept(&backend);
    pack(environment, &backend);
    return result;
}
int fesetenv(const fenv_t *environment) {
    mine_openlibm_fenv_t backend;
    unpack(&backend, environment);
    return mine_openlibm_fesetenv(&backend);
}
int feupdateenv(const fenv_t *environment) {
    mine_openlibm_fenv_t backend;
    unpack(&backend, environment);
    return mine_openlibm_feupdateenv(&backend);
}

/* These upstream operations are static inline in the locked vendor header. */
int feclearexcept(int exceptions) {
    return mine_openlibm_feclearexcept(exceptions);
}
int fegetexceptflag(fexcept_t *flags, int exceptions) {
    return mine_openlibm_fegetexceptflag(flags, exceptions);
}
int fetestexcept(int exceptions) {
    return mine_openlibm_fetestexcept(exceptions);
}
int fegetround(void) {
    return mine_openlibm_fegetround();
}
int fesetround(int direction) {
    return mine_openlibm_fesetround(direction);
}

/* Clients built against the Apple SDK reference the private ABI symbol
 * __math_errhandling (a function returning a pointer to the active mode).
 * Mine's math.h exposes math_errhandling as a constant macro, but imported
 * binaries still bind the symbol. Report the hardware exception mode that
 * OpenLibm was built to honor. */
#define MINE_MATH_ERREXCEPT 2
static int mine_math_errhandling_value = MINE_MATH_ERREXCEPT;
int *__math_errhandling(void) {
    return &mine_math_errhandling_value;
}
