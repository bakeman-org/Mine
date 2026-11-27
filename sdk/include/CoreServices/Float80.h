/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

typedef struct extended80 { uint16_t exponent; uint16_t mantissa[4]; } extended80;

#ifdef __cplusplus
extern "C" {
#endif
void dtox80(const double *value, extended80 *result);
void x80tod(const extended80 *value, double *result);
#ifdef __cplusplus
}
#endif
