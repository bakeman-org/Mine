/* SPDX-License-Identifier: MIT */
#include <CoreServices/FixMath.h>
#include <stdint.h>

Fixed FixDiv(Fixed numerator, Fixed denominator) {
    if (!denominator)
        return numerator < 0 ? INT32_MIN : INT32_MAX;

    int64_t dividend = (int64_t)numerator * 65536;
    int64_t divisor = denominator;
    int negative = (dividend < 0) != (divisor < 0);
    if (dividend < 0) dividend = -dividend;
    if (divisor < 0) divisor = -divisor;
    int64_t magnitude = (dividend + divisor / 2) / divisor;
    int64_t quotient = negative ? -magnitude : magnitude;
    if (quotient > INT32_MAX) return INT32_MAX;
    if (quotient < INT32_MIN) return INT32_MIN;
    return (Fixed)quotient;
}
