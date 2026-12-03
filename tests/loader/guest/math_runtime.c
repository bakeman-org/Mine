/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <float.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "math:%d: %s\n", __LINE__, #x);                                        \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
static int near(double a, double b) {
    return fabs(a - b) <= 4 * DBL_EPSILON;
}
static uint64_t bits(double value) {
    union {
        double d;
        uint64_t u;
    } v = {value};
    return v.u;
}
static unsigned read_flags(void) {
    unsigned r;
    __asm__ volatile("stmxcsr %0" : "=m"(r));
    return r;
}
static void set_flags(unsigned value) {
    __asm__ volatile("ldmxcsr %0" : : "m"(value));
}
int main(void) {
    const double pi = 0x1.921fb54442d18p+1;
    REQUIRE(near(sin(pi / 6), .5) && near(cos(pi / 3), .5) && near(tan(pi / 4), 1));
    REQUIRE(near(asin(.5), pi / 6) && near(acos(.5), pi / 3));
    REQUIRE(near(atan(1), pi / 4) && near(atan2(1, -1), 3 * pi / 4));
    REQUIRE(pow(-2, 3) == -8 && pow(-2, 4) == 16 && near(pow(2, .5), 0x1.6a09e667f3bcdp+0));
    REQUIRE(near(log(0x1.5bf0a8b145769p+1), 1) && sqrt(4) == 2);
    REQUIRE(floor(-1.25) == -2 && ceil(-1.25) == -1 && fmod(-5.5, 2) == -1.5);
    REQUIRE(lroundf(1.5f) == 2 && llroundf(-2.5f) == -3 && roundf(-0.25f) == 0);
    int exponent = 0;
    REQUIRE(frexp(-10, &exponent) == -.625 && exponent == 4);
    REQUIRE(near(exp(1), 0x1.5bf0a8b145769p+1) && cosf(1) == 0x1.14a28p-1f && lround(-1.5) == -2);
    // Hyperbolic reference values were rounded from 400-digit Decimal exp.
    REQUIRE(cosh(0)==1 && cosh(-0.0)==1 && near(cosh(.1),0x1.0147f40224b38p+0));
    REQUIRE(near(cosh(1),0x1.8b07551d9f550p+0) && cosh(-1)==cosh(1));
    REQUIRE(fabs(cosh(710)/0x1.3e21a464507f9p+1023-1)<4*DBL_EPSILON);
    REQUIRE(near(sinh(1),0x1.2cd9fc44eb982p+0) && sinh(-1)==-sinh(1));
    REQUIRE(bits(sinh(-0.0))==UINT64_C(0x8000000000000000));
    REQUIRE(near(tanh(1),0x1.85efab514f394p-1) && tanh(INFINITY)==1 && tanh(-INFINITY)==-1);
    REQUIRE(isinf(cosh(INFINITY)) && isinf(cosh(-INFINITY)) && isnan(cosh(NAN)) && isnan(tanh(NAN)));
    REQUIRE(hypot(3,4)==5 && isfinite(hypot(DBL_MAX/2,DBL_MAX/2)) && isinf(hypot(INFINITY,NAN)));
    REQUIRE(hypot(0x1p-1074,0x1p-1074)==0x1p-1074);
    REQUIRE(hypotf(3,4)==5 && hypotf(-3,-4)==5 && !signbit(hypotf(-0.0f,-0.0f)));
    REQUIRE(isinf(hypotf(INFINITY,NAN)) && isnan(hypotf(NAN,1)) && hypotf(0x1p-149f,0)==0x1p-149f);
    REQUIRE(isfinite(hypotf(FLT_MAX/2,FLT_MAX/2)) && isinf(hypotf(FLT_MAX,FLT_MAX)));
    REQUIRE(fabs(atan2f(1,-1)-3*pi/4)<2*FLT_EPSILON && fabs(sinf(1)-0x1.aed548p-1)<FLT_EPSILON);
    float integral = 0;
    REQUIRE(fabs(atanf(1) - pi / 4) < FLT_EPSILON &&
            fabs(tanf((float)(pi / 4)) - 1) < 2 * FLT_EPSILON);
    REQUIRE(modff(-3.25f, &integral) == -.25f && integral == -3);
    REQUIRE(signbit(modff(-4.0f, &integral)) && integral == -4);
    REQUIRE(powf(-2,3)==-8 && powf(.25f,.5f)==.5f);
    REQUIRE(fabs((double)powf(1.25f,2.25f)-0x1.a6f2d2p+0)<=0x1p-23); // one binary32 ulp
    REQUIRE(powf(2,-149)==0x1p-149f && powf(2,127)==0x1p127f);
    REQUIRE(llrint(2.5)==2 && llrint(-1.5)==-2 && llrint(0x1.fffffffffffffp+62)==9223372036854774784LL);
    REQUIRE(trunc(-1.25)==-1 && bits(trunc(-.25))==UINT64_C(0x8000000000000000));
    const char *tag = "Type=Video/MP4";
    REQUIRE(strcasestr(tag, "vIdEo/") == tag + 5 && strcasestr(tag, "") == tag && !strcasestr(tag, "MOV"));
    unsigned char buf[52] = {0}, pattern[16];
    for (unsigned i = 0; i < 16; ++i) pattern[i] = i + 1;
    memset_pattern16(buf + 1, pattern, 49);
    for (unsigned i = 0; i < 49; ++i) REQUIRE(buf[1+i] == pattern[i % 16]);
    REQUIRE(!buf[0] && !buf[50]);
    double integer;
    REQUIRE(modf(-1.25, &integer) == -.25 && integer == -1);
    REQUIRE(bits(fmod(-4, 2)) == UINT64_C(0x8000000000000000));
    REQUIRE(bits(sqrt(-0.0)) == UINT64_C(0x8000000000000000));
    REQUIRE(bits(copysign(0, -1)) == UINT64_C(0x8000000000000000));
    REQUIRE(bits(fabs(-0.0)) == 0 && scalbn(1, -1074) == 0x1p-1074);
    REQUIRE(scalbn(0x1p-1074, 1074) == 1 && isinf(scalbn(1, 1024)));
    // Independently calculated with 450-digit Decimal Gauss-Legendre pi and
    // Taylor series. This exercises the multiword huge-argument reducer.
    REQUIRE(near(sin(0x1p1000), -0x1.460b8ae1c886ep-3));
    REQUIRE(near(cos(0x1p1000), 0x1.f9785160c8815p-1));
    unsigned saved = read_flags();
    set_flags(saved & ~0x3fu);
    REQUIRE(isnan(sqrt(-1)) && (read_flags() & 1));
    set_flags(saved & ~0x3fu);
    REQUIRE(isinf(log(0)) && signbit(log(0)) && (read_flags() & 4));
    set_flags(saved & ~0x3fu);
    REQUIRE(isnan(pow(-1, .5)) && (read_flags() & 1));
    set_flags(saved);
    REQUIRE(isnan(sin(INFINITY)) && isnan(fmod(1, 0)) && isnan(acos(2)));
    void *lapack = dlopen("/System/Library/Frameworks/Accelerate.framework/Versions/A/Frameworks/"
                          "vecLib.framework/Versions/A/libLAPACK.dylib", RTLD_NOW | RTLD_FIRST);
    REQUIRE(lapack);
    typedef void (*Sgesv)(const int *,const int *,float *,const int *,int *,float *,const int *,int *);
    Sgesv sgesv = (Sgesv)dlsym(lapack, "sgesv_");
    REQUIRE(sgesv);
    int n = 2, nrhs = 1, lda = 2, ldb = 2, pivots[2] = {0}, info = -1;
    float matrix[4] = {3, 1, 1, 2}, solution[2] = {9, 8};
    sgesv(&n, &nrhs, matrix, &lda, pivots, solution, &ldb, &info);
    REQUIRE(info == 0 && pivots[0] == 1 && pivots[1] == 2 &&
            fabsf(solution[0] - 2) < FLT_EPSILON && fabsf(solution[1] - 3) < FLT_EPSILON);
    typedef int (*Spotrf)(char *,int *,float *,int *,int *);
    typedef int (*Dpotrf)(char *,int *,double *,int *,int *);
    typedef int (*Sposv)(char *,int *,int *,float *,int *,float *,int *,int *);
    typedef int (*Dposv)(char *,int *,int *,double *,int *,double *,int *,int *);
    typedef int (*Sgeqrf)(int *,int *,float *,int *,float *,float *,int *,int *);
    typedef int (*Dgeqrf)(int *,int *,double *,int *,double *,double *,int *,int *);
    Spotrf spotrf = (Spotrf)dlsym(lapack, "spotrf_");
    Dpotrf dpotrf = (Dpotrf)dlsym(lapack, "dpotrf_");
    Sposv sposv = (Sposv)dlsym(lapack, "sposv_");
    Dposv dposv = (Dposv)dlsym(lapack, "dposv_");
    Sgeqrf sgeqrf = (Sgeqrf)dlsym(lapack, "sgeqrf_");
    Dgeqrf dgeqrf = (Dgeqrf)dlsym(lapack, "dgeqrf_");
    REQUIRE(spotrf && dpotrf && sposv && dposv && sgeqrf && dgeqrf);
    char upper = 'U';
    float sfactor[4] = {4, 2, 2, 3};
    double dfactor[4] = {4, 2, 2, 3};
    info = -1;
    spotrf(&upper, &n, sfactor, &lda, &info);
    REQUIRE(info == 0 && sfactor[0] == 2 && sfactor[2] == 1 &&
            fabsf(sfactor[3] - sqrtf(2)) <= 4 * FLT_EPSILON);
    info = -1;
    dpotrf(&upper, &n, dfactor, &lda, &info);
    REQUIRE(info == 0 && dfactor[0] == 2 && dfactor[2] == 1 &&
            fabs(dfactor[3] - sqrt(2)) <= 4 * DBL_EPSILON);
    float srhs[2] = {10, 11};
    double drhs[2] = {10, 11};
    float smatrix[4] = {4, 2, 2, 3};
    double dmatrix[4] = {4, 2, 2, 3};
    info = -1;
    sposv(&upper, &n, &nrhs, smatrix, &lda, srhs, &ldb, &info);
    REQUIRE(info == 0 && fabsf(srhs[0] - 1) <= 4 * FLT_EPSILON &&
            fabsf(srhs[1] - 3) <= 4 * FLT_EPSILON);
    info = -1;
    dposv(&upper, &n, &nrhs, dmatrix, &lda, drhs, &ldb, &info);
    REQUIRE(info == 0 && fabs(drhs[0] - 1) <= 4 * DBL_EPSILON &&
            fabs(drhs[1] - 3) <= 4 * DBL_EPSILON);
    int columns = 1, lwork = 8;
    float sqr[2] = {3, 4}, stau[1] = {0}, swork[8];
    double dqr[2] = {3, 4}, dtau[1] = {0}, dwork[8];
    info = -1;
    sgeqrf(&n, &columns, sqr, &lda, stau, swork, &lwork, &info);
    REQUIRE(info == 0 && sqr[0] == -5 && sqr[1] == .5f &&
            fabsf(stau[0] - 1.6f) <= 4 * FLT_EPSILON);
    info = -1;
    dgeqrf(&n, &columns, dqr, &lda, dtau, dwork, &lwork, &info);
    REQUIRE(info == 0 && dqr[0] == -5 && dqr[1] == .5 &&
            fabs(dtau[0] - 1.6) <= 4 * DBL_EPSILON);
    void *blas = dlopen("/System/Library/Frameworks/Accelerate.framework/Versions/A/Frameworks/"
                        "vecLib.framework/Versions/A/libBLAS.dylib", RTLD_NOW | RTLD_FIRST);
    REQUIRE(blas);
    typedef void (*Dgemm)(int,int,int,int,int,int,double,const double *,int,
                          const double *,int,double,double *,int);
    Dgemm dgemm = (Dgemm)dlsym(blas, "cblas_dgemm");
    REQUIRE(dgemm);
    const double ca[4] = {1, 3, 2, 4}, cb[4] = {5, 7, 6, 8};
    double cc[4] = {0};
    dgemm(102, 111, 111, 2, 2, 2, 1, ca, 2, cb, 2, 0, cc, 2);
    REQUIRE(cc[0] == 19 && cc[1] == 43 && cc[2] == 22 && cc[3] == 50);
    const double ra[4] = {1, 2, 3, 4}, rb[4] = {5, 6, 7, 8};
    double rc[4] = {0};
    dgemm(101, 111, 111, 2, 2, 2, 1, ra, 2, rb, 2, 0, rc, 2);
    REQUIRE(rc[0] == 19 && rc[1] == 22 && rc[2] == 43 && rc[3] == 50);
    typedef void (*Cgemm)(int,int,int,int,int,int,const void *,const void *,int,
                          const void *,int,const void *,void *,int);
    Cgemm cgemm = (Cgemm)dlsym(blas, "cblas_cgemm");
    Cgemm zgemm = (Cgemm)dlsym(blas, "cblas_zgemm");
    REQUIRE(cgemm && zgemm);
    const float one[2] = {1, 0}, zero[2] = {0, 0};
    const float complex_a[2] = {1, 2}, complex_b[2] = {3, 4};
    float complex_c[2] = {0, 0};
    cgemm(102, 111, 111, 1, 1, 1, one, complex_a, 1, complex_b, 1, zero, complex_c, 1);
    REQUIRE(complex_c[0] == -5 && complex_c[1] == 10);
    const double zone[2] = {1, 0}, zzero[2] = {0, 0};
    const double zcomplex_a[2] = {1, 2}, zcomplex_b[2] = {3, 4};
    double zcomplex_c[2] = {0, 0};
    zgemm(102, 113, 111, 1, 1, 1, zone, zcomplex_a, 1, zcomplex_b, 1, zzero, zcomplex_c, 1);
    REQUIRE(zcomplex_c[0] == 11 && zcomplex_c[1] == -2);
    REQUIRE(!dlclose(blas));
    REQUIRE(!dlclose(lapack));
    puts("math:binary64 trig huge-reduction powers rounding signed-zero subnormal ieee-exceptions");
    return 0;
}
