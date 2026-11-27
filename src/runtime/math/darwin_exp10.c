/* SPDX-License-Identifier: MIT
 * Darwin's binary32/binary64 base-ten exponential names over the locked
 * OpenLibm power implementation. Keep the base exact and let its split-log
 * reducer handle fractional exponents, subnormals and IEEE exceptions; forming
 * exp(x * log(10)) would lose accuracy near the ends of the exponent range.
 * This translation unit must retain the math recipe's -fno-builtin flag so a
 * compiler cannot turn pow(10,x) back into a recursive __exp10 call.
 */
#include <math.h>
#include <stdint.h>

double __exp10(double exponent) {
    return pow(10.0, exponent);
}

float __exp10f(float exponent) {
    return powf(10.0f, exponent);
}

double __cospi(double value) {
    if (!isfinite(value)) return value - value;
    double phase = fabs(value);
    if (phase >= 0x1p53) return 1;
    uint64_t integer = (uint64_t)phase;
    double fraction = phase - (double)integer;
    const double pi = 0x1.921fb54442d18p+1;
    const double piTail = 0x1.1a62633145c07p-53;
    if (fraction == 0.5) return 0;
    if (fraction > 0.5) {
        fraction = 1.0 - fraction;
        ++integer;
    }
    double result;
    if (fraction < 0.25) {
        result = cos(fraction * pi);
    } else {
        double distance = 0.5 - fraction;
        result = sin(distance * pi + distance * piTail);
    }
    return (integer & 1) ? -result : result;
}

int __isinfd(double value) { return __builtin_isinf(value) != 0; }
int __isnand(double value) { return __builtin_isnan(value) != 0; }

int __isinff(float value) { return __builtin_isinf(value) != 0; }

double __sinpi(double value) {
    if (!isfinite(value)) return value - value;
    double x = fabs(value);
    if (x >= 0x1p53) return copysign(0.0, value);
    uint64_t whole = (uint64_t)x;
    double f = x - (double)whole;
    if (f > .5) f = 1 - f;
    const double pi = 0x1.921fb54442d18p+1, tail = 0x1.1a62633145c07p-53;
    double result = f <= .25 ? sin(f*pi + f*tail) : cos((.5-f)*pi + (.5-f)*tail);
    return (!!signbit(value) != !!(whole & 1)) ? -result : result;
}

struct mine_sincospi_result { double sine, cosine; };
struct mine_sincospi_result __sincospi_stret(double value) {
    return (struct mine_sincospi_result){__sinpi(value), __cospi(value)};
}
