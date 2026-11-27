/* SPDX-License-Identifier: MIT */
#include <CoreServices/Float80.h>
#include <math.h>
#include <string.h>

// The serialized SANE format has a big-endian exponent followed by an
// explicit integer bit and 63 fraction bits, including on x86-64 hosts.
void dtox80(const double *value, extended80 *result) {
    if (!value || !result) return;
    uint64_t source;
    memcpy(&source, value, sizeof(source));
    uint16_t sign = source >> 48 & 0x8000;
    uint16_t exponent = source >> 52 & 0x7ff;
    uint64_t fraction = source & UINT64_C(0x000fffffffffffff);
    uint64_t mantissa = 0;
    uint16_t adjusted = 0;
    if (exponent == 0x7ff) {
        adjusted = 0x7fff;
        mantissa = UINT64_C(1) << 63 | fraction << 11;
    } else if (exponent) {
        adjusted = exponent + (16383 - 1023);
        mantissa = UINT64_C(1) << 63 | fraction << 11;
    } else if (fraction) {
        unsigned shift = __builtin_clzll(fraction);
        adjusted = 16383 - 1011 - shift;
        mantissa = fraction << shift;
    }
    uint16_t bigExponent = __builtin_bswap16(sign | adjusted);
    uint64_t bigMantissa = __builtin_bswap64(mantissa);
    memcpy((uint8_t *)result, &bigExponent, sizeof(bigExponent));
    memcpy((uint8_t *)result + 2, &bigMantissa, sizeof(bigMantissa));
}

void x80tod(const extended80 *value, double *result) {
    if (!value || !result) return;
    uint16_t exponent;
    uint64_t mantissa;
    memcpy(&exponent, (const uint8_t *)value, sizeof(exponent));
    memcpy(&mantissa, (const uint8_t *)value + 2, sizeof(mantissa));
    exponent = __builtin_bswap16(exponent);
    mantissa = __builtin_bswap64(mantissa);
    uint64_t sign = (uint64_t)(exponent & 0x8000) << 48;
    uint16_t magnitude = exponent & 0x7fff;
    if (magnitude == 0x7fff) {
        uint64_t fraction = (mantissa & UINT64_C(0x7fffffffffffffff)) >> 11;
        if (!fraction && mantissa != (UINT64_C(1) << 63)) fraction = UINT64_C(1) << 51;
        uint64_t ieee = sign | UINT64_C(0x7ff0000000000000) | fraction;
        memcpy(result, &ieee, sizeof(ieee));
        return;
    }
    int unbiased = (magnitude ? magnitude : 1) - 16383;
    long double number = ldexpl((long double)mantissa, unbiased - 63);
    *result = (double)(sign ? -number : number);
}
