/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <string.h>

static inline float mine_half_to_float(uint16_t value) {
    uint32_t sign = (uint32_t)(value & 0x8000) << 16;
    unsigned exponent = (value >> 10) & 31;
    unsigned fraction = value & 1023;
    uint32_t bits;
    if (!exponent && fraction) {
        unsigned shift = __builtin_clz(fraction) - 21;
        bits = sign | ((113 - shift) << 23) | (((fraction << shift) & 1023) << 13);
    } else {
        unsigned normalized = exponent == 31 ? 255 : exponent ? exponent + 112 : 0;
        bits = sign | (normalized << 23) | (fraction << 13);
    }
    float result;
    memcpy(&result, &bits, sizeof(result));
    return result;
}

static inline uint16_t mine_float_to_half(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    uint16_t sign = (uint16_t)((bits >> 16) & 0x8000);
    uint32_t fraction = bits & 0x7fffff;
    int exponent = (int)((bits >> 23) & 255) - 127;
    if (exponent == 128) return sign | (fraction ? (0x7e00 | (fraction >> 13)) : 0x7c00);
    if (exponent > 15) return sign | 0x7c00;
    if (exponent < -25) return sign;
    if (exponent < -14) {
        unsigned shift = (unsigned)(-exponent - 1);
        uint32_t significand = fraction | (1u << 23);
        uint32_t rounding = ((1u << (shift - 1)) - 1) + ((significand >> shift) & 1);
        return sign | (uint16_t)((significand + rounding) >> shift);
    }
    unsigned rounded = (fraction + 4095 + ((fraction >> 13) & 1)) >> 13;
    return sign | (uint16_t)(((unsigned)(exponent + 15) << 10) + rounded);
}
