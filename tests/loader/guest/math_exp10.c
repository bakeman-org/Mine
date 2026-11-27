/* SPDX-License-Identifier: MIT
 * Expected values independently rounded from Decimal base-ten exponentiation
 * at 1000 digits, using each input's exact binary value. */
#include <math.h>
#include <fenv.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr,"math-exp10:%d %s\n",__LINE__,#x); return 1; } } while (0)
static double (*volatile base10)(double)=__exp10;
static float (*volatile base10f)(float)=__exp10f;
static uint64_t bits64(double x) { union { double f; uint64_t u; } v={x};return v.u; }
static uint32_t bits32(float x) { union { float f; uint32_t u; } v={x};return v.u; }
static const struct {double in,out;} cases64[]={
    {-0x1.4300000000000p+8, 0x0.0000000000002p-1022},
    {-0x1.4080000000000p+8, 0x0.0000000000280p-1022},
    {-0x1.3600000000000p+8, 0x0.012688b70e62bp-1022},
    {-0x1.3400000000000p+8, 0x0.730d67819e8d2p-1022},
    {-0x1.3380000000000p+8, 0x1.6bd3d7ae36ea2p-1022},
    {-0x1.9000000000000p+6, 0x1.bff2ee48e0530p-333},
    {-0x1.5400000000000p+5, 0x1.c355d9759b24ap-142},
    {-0x1.6000000000000p+4, 0x1.e392010175ee6p-74},
    {-0x1.921fb54442d18p+1, 0x1.7a6c3add2d6f9p-11},
    {-0x1.0000000000000p+0, 0x1.999999999999ap-4},
    {-0x1.0000000000000p-3, 0x1.7ff2224115d9ap-1},
    {-0x1.19799812dea11p-40, 0x1.fffffffffaefcp-1},
    {0x1.19799812dea11p-40, 0x1.0000000002882p+0},
    {0x1.999999999999ap-4, 0x1.4248ef8fc2604p+0},
    {0x1.0000000000000p-3, 0x1.5561a91ba8144p+0},
    {0x1.0000000000000p+0, 0x1.4000000000000p+3},
    {0x1.921fb54442d18p+1, 0x1.5a5d2ab3e544ap+10},
    {0x1.6000000000000p+4, 0x1.0f0cf064dd592p+73},
    {0x1.5400000000000p+5, 0x1.2268ca5e8c4e3p+141},
    {0x1.9000000000000p+6, 0x1.249ad2594c37dp+332},
    {0x1.3380000000000p+8, 0x1.68423588e3be1p+1021},
    {0x1.3400000000000p+8, 0x1.1ccf385ebc8a0p+1023},
    {0x1.3440000000000p+8, 0x1.fa788589d81d3p+1023},
    {0x1.34413404ea4a9p+8, 0x1.fffb4dd50f1dfp+1023},
};
static const struct {float in,out;} cases32[]={
    {-0x1.6800000000000p+5f, 0x1.0000000000000p-149f},
    {-0x1.6400000000000p+5f, 0x1.0000000000000p-148f},
    {-0x1.4000000000000p+5f, 0x1.16c2000000000p-133f},
    {-0x1.3000000000000p+5f, 0x1.b38fb80000000p-127f},
    {-0x1.6000000000000p+4f, 0x1.e392020000000p-74f},
    {-0x1.921fb60000000p+1f, 0x1.7a6c360000000p-11f},
    {-0x1.0000000000000p+0f, 0x1.99999a0000000p-4f},
    {-0x1.0000000000000p-3f, 0x1.7ff2220000000p-1f},
    {-0x1.ad7f2a0000000p-24f, 0x1.fffff80000000p-1f},
    {0x1.ad7f2a0000000p-24f, 0x1.0000040000000p+0f},
    {0x1.99999a0000000p-4f, 0x1.4248f00000000p+0f},
    {0x1.0000000000000p-3f, 0x1.5561aa0000000p+0f},
    {0x1.0000000000000p+0f, 0x1.4000000000000p+3f},
    {0x1.921fb60000000p+1f, 0x1.5a5d300000000p+10f},
    {0x1.4000000000000p+3f, 0x1.2a05f20000000p+33f},
    {0x1.6000000000000p+4f, 0x1.0f0cf00000000p+73f},
    {0x1.2c00000000000p+5f, 0x1.7ca5340000000p+124f},
    {0x1.3000000000000p+5f, 0x1.2ced320000000p+126f},
    {0x1.3400000000000p+5f, 0x1.dbce820000000p+127f},
};
int main(void) {
    for(unsigned i=0;i<sizeof(cases64)/sizeof(*cases64);++i) {
        uint64_t actual=bits64(base10(cases64[i].in)),expected=bits64(cases64[i].out);
        CHECK(actual>expected ? actual-expected<=2 : expected-actual<=2);
    }
    for(unsigned i=0;i<sizeof(cases32)/sizeof(*cases32);++i) {
        uint32_t actual=bits32(base10f(cases32[i].in)),expected=bits32(cases32[i].out);
        CHECK(actual>expected ? actual-expected<=2 : expected-actual<=2);
    }
    CHECK(base10(0)==1 && base10(-0.0)==1 && base10f(0)==1 && base10f(-0.0f)==1);
    CHECK(isinf(base10(INFINITY)) && !signbit(base10(INFINITY)) && bits64(base10(-INFINITY))==0);
    CHECK(isinf(base10f(INFINITY)) && !signbit(base10f(INFINITY)) && bits32(base10f(-INFINITY))==0);
    CHECK(isnan(base10(NAN)) && isnan(base10f(NAN)));
    feclearexcept(FE_ALL_EXCEPT);
    CHECK(isinf(base10(309)) && fetestexcept(FE_OVERFLOW) && fetestexcept(FE_INEXACT));
    feclearexcept(FE_ALL_EXCEPT);
    CHECK(base10(-400)==0 && fetestexcept(FE_UNDERFLOW) && fetestexcept(FE_INEXACT));
    feclearexcept(FE_ALL_EXCEPT);
    CHECK(isinf(base10f(39)) && fetestexcept(FE_OVERFLOW) && fetestexcept(FE_INEXACT));
    feclearexcept(FE_ALL_EXCEPT);
    CHECK(base10f(-60)==0 && fetestexcept(FE_UNDERFLOW) && fetestexcept(FE_INEXACT));
    fenv_t saved;CHECK(fegetenv(&saved)==0);
    const int modes[]={FE_TONEAREST,FE_DOWNWARD,FE_UPWARD,FE_TOWARDZERO};
    for(unsigned i=0;i<4;++i) {
        CHECK(fesetround(modes[i])==0);(void)base10(.125);(void)base10f(.125f);CHECK(fegetround()==modes[i]);
    }
    CHECK(fesetenv(&saved)==0);
    printf("math-exp10:%u checks binary32/binary64 fractional/extreme/subnormal/IEEE flags/environment\n",checks);
    return 0;
}
