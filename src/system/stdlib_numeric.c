/* SPDX-License-Identifier: MIT */
#include <stdlib.h>
#include <math.h>

div_t div(int numerator, int denominator) {
    return (div_t){numerator / denominator, numerator % denominator};
}
ldiv_t ldiv(long numerator, long denominator) {
    return (ldiv_t){numerator / denominator, numerator % denominator};
}
lldiv_t lldiv(long long numerator, long long denominator) {
    return (lldiv_t){numerator / denominator, numerator % denominator};
}

float nanf(const char *tagp) {
    (void)tagp;
    union { unsigned bits; float value; } nan = {0x7fc00000u};
    return nan.value;
}

double nan(const char *tagp) {
    (void)tagp;
    union { unsigned long long bits; double value; } nan = {0x7ff8000000000000ull};
    return nan.value;
}

double atof(const char *s) {
    return strtod(s, NULL);
}
