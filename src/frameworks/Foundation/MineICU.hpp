/* SPDX-License-Identifier: MIT */
#pragma once
#import "FoundationPrivate.h"
#include <unicode/utypes.h>
#include <vector>
namespace mine::intl {
using Units = std::vector<UChar>;
inline Units units(NSString *text) {
    if (text.length > INT32_MAX)
        mineRaise(NSRangeException, @"Unicode input is too long");
    Units u(text.length);
    if (!u.empty())
        [text getCharacters:(unichar *)u.data()];
    return u;
}
inline NSString *string(const UChar *p, int32_t n) {
    return [NSString stringWithCharacters:(const unichar *)p length:n];
}
template <class Format> NSString *output(Format format) {
    UChar local[96];
    UErrorCode e = U_ZERO_ERROR;
    int32_t n = format(local, 96, &e);
    if (e == U_BUFFER_OVERFLOW_ERROR) {
        if (n < 0 || n >= INT32_MAX)
            return nil;
        Units large((size_t)n + 1);
        e = U_ZERO_ERROR;
        n = format(large.data(), (int32_t)large.size(), &e);
        return U_SUCCESS(e) ? string(large.data(), n) : nil;
    }
    return U_SUCCESS(e) ? string(local, n) : nil;
}
} // namespace mine::intl
