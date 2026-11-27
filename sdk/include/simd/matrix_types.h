/* SPDX-License-Identifier: MIT */
#pragma once

typedef float simd_float2 __attribute__((ext_vector_type(2)));
typedef float simd_float3 __attribute__((ext_vector_type(3)));
typedef float simd_float4 __attribute__((ext_vector_type(4)));
typedef double simd_double2 __attribute__((ext_vector_type(2)));
typedef double simd_double3 __attribute__((ext_vector_type(3), aligned(32)));
typedef double simd_double4 __attribute__((ext_vector_type(4), aligned(32)));

typedef struct { simd_float2 columns[2]; } simd_float2x2;
typedef struct { simd_float3 columns[3]; } simd_float3x3;
typedef struct { simd_float4 columns[4]; } simd_float4x4;
typedef struct { simd_double2 columns[2]; } simd_double2x2;
typedef struct { simd_double3 columns[3]; } simd_double3x3;
typedef struct { simd_double4 columns[4]; } simd_double4x4;
