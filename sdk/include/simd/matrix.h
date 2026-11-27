/* SPDX-License-Identifier: MIT */
#pragma once
#include <simd/matrix_types.h>

#ifdef __cplusplus
extern "C" {
#endif
extern const simd_float2x2 matrix_identity_float2x2;
extern const simd_float3x3 matrix_identity_float3x3;
extern const simd_float4x4 matrix_identity_float4x4;
extern const simd_double2x2 matrix_identity_double2x2;
extern const simd_double3x3 matrix_identity_double3x3;
extern const simd_double4x4 matrix_identity_double4x4;
simd_float2x2 __invert_f2(simd_float2x2);
simd_float3x3 __invert_f3(simd_float3x3);
simd_float4x4 __invert_f4(simd_float4x4);
simd_double2x2 __invert_d2(simd_double2x2);
simd_double3x3 __invert_d3(simd_double3x3);
simd_double4x4 __invert_d4(simd_double4x4);
#ifdef __cplusplus
}
#endif

static inline __attribute__((overloadable)) simd_float2x2 simd_inverse(simd_float2x2 matrix) { return __invert_f2(matrix); }
static inline __attribute__((overloadable)) simd_float3x3 simd_inverse(simd_float3x3 matrix) { return __invert_f3(matrix); }
static inline __attribute__((overloadable)) simd_float4x4 simd_inverse(simd_float4x4 matrix) { return __invert_f4(matrix); }
static inline __attribute__((overloadable)) simd_double2x2 simd_inverse(simd_double2x2 matrix) { return __invert_d2(matrix); }
static inline __attribute__((overloadable)) simd_double3x3 simd_inverse(simd_double3x3 matrix) { return __invert_d3(matrix); }
static inline __attribute__((overloadable)) simd_double4x4 simd_inverse(simd_double4x4 matrix) { return __invert_d4(matrix); }
