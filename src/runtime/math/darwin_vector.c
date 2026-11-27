/* SPDX-License-Identifier: MIT -- x86 Darwin vector and paired trigonometry ABI. */
#include <math.h>
#include <simd/matrix.h>
/* The paired OpenLibm kernels share one range reduction for both results. */
extern void sincos(double,double *,double *);
extern void sincosf(float,float *,float *);
struct __double2 __sincos_stret(double x){
    struct __double2 r;sincos(x,&r.__sinval,&r.__cosval);return r;
}
struct __float2 __sincosf_stret(float x){
    struct __float2 r;sincosf(x,&r.__sinval,&r.__cosval);return r;
}
_Static_assert(sizeof(simd_float3x3) == 48 && _Alignof(simd_float3x3) == 16, "Darwin float3x3 ABI");
_Static_assert(sizeof(simd_double3x3) == 96 && _Alignof(simd_double3x3) == 32, "Darwin double3x3 ABI");

const simd_float2x2 matrix_identity_float2x2 = {{{1,0},{0,1}}};
const simd_float3x3 matrix_identity_float3x3 = {{{1,0,0},{0,1,0},{0,0,1}}};
const simd_float4x4 matrix_identity_float4x4 = {{{1,0,0,0},{0,1,0,0},{0,0,1,0},{0,0,0,1}}};
const simd_double2x2 matrix_identity_double2x2 = {{{1,0},{0,1}}};
const simd_double3x3 matrix_identity_double3x3 = {{{1,0,0},{0,1,0},{0,0,1}}};
const simd_double4x4 matrix_identity_double4x4 = {{{1,0,0,0},{0,1,0,0},{0,0,1,0},{0,0,0,1}}};

/* The Darwin SIMD matrix ABI returns two column vectors in XMM0/XMM1. */
simd_float2x2 __invert_f2(simd_float2x2 matrix) {
    const simd_float2 first=matrix.columns[0],second=matrix.columns[1];
    const double determinant=(double)first[0]*second[1]-(double)second[0]*first[1];
    const double reciprocal=1.0/determinant;
    return (simd_float2x2){{
        {(float)(second[1]*reciprocal),(float)(-first[1]*reciprocal)},
        {(float)(-second[0]*reciprocal),(float)(first[0]*reciprocal)}
    }};
}

/* Work in row order with scaled partial pivoting. Extended intermediates
 * retain representable double inverses even near double's exponent limits. */
static void invert_square(long double rows[4][8], unsigned size) {
    long double scale[4];
    for (unsigned row = 0; row < size; ++row) {
        scale[row] = 0;
        for (unsigned col = 0; col < size; ++col) {
            long double magnitude = __builtin_fabsl(rows[row][col]);
            if (magnitude > scale[row]) scale[row] = magnitude;
        }
    }
    for (unsigned col = 0; col < size; ++col) {
        unsigned pivot = col;
        long double best = 0;
        for (unsigned row = col; row < size; ++row) {
            long double ratio = scale[row] ? __builtin_fabsl(rows[row][col]) / scale[row] : 0;
            if (ratio > best) { best = ratio; pivot = row; }
        }
        if (pivot != col) {
            for (unsigned k = 0; k < 2 * size; ++k) {
                long double swap = rows[col][k]; rows[col][k] = rows[pivot][k]; rows[pivot][k] = swap;
            }
            scale[pivot] = scale[col];
        }
        long double diagonal = rows[col][col];
        if (!diagonal) {
            for (unsigned row = 0; row < size; ++row)
                for (unsigned k = size; k < 2 * size; ++k) rows[row][k] = NAN;
            return;
        }
        for (unsigned k = col + 1; k < 2 * size; ++k) rows[col][k] /= diagonal;
        for (unsigned row = 0; row < size; ++row) {
            if (row == col) continue;
            long double factor = rows[row][col];
            for (unsigned k = col + 1; k < 2 * size; ++k) rows[row][k] -= factor * rows[col][k];
        }
    }
}

#define INVERSE(NAME, TYPE, SIZE) \
TYPE NAME(TYPE matrix) { \
    long double rows[4][8]; \
    for (unsigned row = 0; row < SIZE; ++row) \
        for (unsigned col = 0; col < SIZE; ++col) { \
            rows[row][col] = matrix.columns[col][row]; \
            rows[row][SIZE + col] = row == col ? 1 : 0; \
        } \
    invert_square(rows, SIZE); \
    TYPE result = {0}; \
    for (unsigned row = 0; row < SIZE; ++row) \
        for (unsigned col = 0; col < SIZE; ++col) result.columns[col][row] = rows[row][SIZE + col]; \
    return result; \
}
INVERSE(__invert_f3, simd_float3x3, 3)
INVERSE(__invert_f4, simd_float4x4, 4)
INVERSE(__invert_d2, simd_double2x2, 2)
INVERSE(__invert_d3, simd_double3x3, 3)
INVERSE(__invert_d4, simd_double4x4, 4)
#undef INVERSE

float _simd_orient_vf2(simd_float2 a, simd_float2 b) {
    const double determinant = (double)a[0]*b[1] - (double)a[1]*b[0];
    const float rounded = (float)determinant;
    return !rounded && determinant ? (float)__builtin_copysign(0x1p-149f, determinant) : rounded;
}

simd_float4 _simd_exp2_f4(simd_float4 v){return (simd_float4){exp2f(v[0]),exp2f(v[1]),exp2f(v[2]),exp2f(v[3])};}
simd_float4 _simd_log2_f4(simd_float4 v){return (simd_float4){log2f(v[0]),log2f(v[1]),log2f(v[2]),log2f(v[3])};}
simd_float4 _simd_log_f4(simd_float4 v){return (simd_float4){logf(v[0]),logf(v[1]),logf(v[2]),logf(v[3])};}
simd_float4 _simd_pow_f4(simd_float4 v,simd_float4 e){return (simd_float4){powf(v[0],e[0]),powf(v[1],e[1]),powf(v[2],e[2]),powf(v[3],e[3])};}
