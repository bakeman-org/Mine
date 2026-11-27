/* SPDX-License-Identifier: MIT */
#pragma once
#include "../../text/GraphemeState.hpp"
namespace mine::text {
inline uint32_t nextScalar(NSString *s, NSUInteger &i, NSUInteger n) {
    uint32_t cp = [s characterAtIndex:i++];
    if (cp >= 0xd800 && cp <= 0xdbff && i < n) {
        uint32_t lo = [s characterAtIndex:i];
        if (lo >= 0xdc00 && lo <= 0xdfff) {
            ++i;
            return 0x10000 + ((cp - 0xd800) << 10) + lo - 0xdc00;
        }
    }
    return cp;
}
inline NSUInteger scalarStart(NSString *s, NSUInteger i) {
    if (i) {
        unichar c = [s characterAtIndex:i];
        if (c >= 0xdc00 && c <= 0xdfff) {
            unichar hi = [s characterAtIndex:i - 1];
            if (hi >= 0xd800 && hi <= 0xdbff)
                return i - 1;
        }
    }
    return i;
}
// Start at the nearest boundary decidable from its two adjacent scalars. RI
// parity, Indic linkers and pictographic ZWJ chains require more lookbehind.
inline NSUInteger restart(NSString *s, NSUInteger index, NSUInteger n) {
    NSUInteger i = scalarStart(s, index), next = i;
    uint8_t current = property(nextScalar(s, next, n));
    while (i) {
        NSUInteger prior = scalarStart(s, i - 1), after = prior;
        uint8_t flags = property(nextScalar(s, after, n));
        GraphemeState pair;
        pair.consume(flags);
        bool contextual =
            ((current & 15) == Regional_Indicator && pair.prev == Regional_Indicator) ||
            ((current & 16) && pair.prev == ZWJ) || ((current >> 5) == 1 && (flags >> 5) >= 2);
        if (!contextual && pair.boundary(current))
            return i;
        current = flags;
        i = prior;
    }
    return 0;
}
inline NSRange composed(NSString *s, NSRange range) {
    mineCheckRange(range, s.length);
    if (range.location == s.length)
        return range;
    GraphemeState state;
    NSUInteger n = s.length, i = restart(s, range.location, n), begin = i, first = i,
               end = NSMaxRange(range);
    while (i < n) {
        NSUInteger pos = i;
        uint8_t flags = property(nextScalar(s, i, n));
        if (pos == begin || state.boundary(flags)) {
            if (pos <= range.location)
                first = pos;
            if (pos >= end)
                return NSMakeRange(first, pos - first);
        }
        state.consume(flags);
    }
    return NSMakeRange(first, n - first);
}
} // namespace mine::text
