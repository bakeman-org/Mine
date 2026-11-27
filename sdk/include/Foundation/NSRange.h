/* SPDX-License-Identifier: MIT */
#pragma once
#include <Foundation/NSObjCRuntime.h>
typedef struct _NSRange {
    NSUInteger location, length;
} NSRange;
typedef NSRange *NSRangePointer;
static inline NSRange NSMakeRange(NSUInteger location, NSUInteger length) {
    NSRange result = {location, length};
    return result;
}
static inline NSUInteger NSMaxRange(NSRange range) {
    return range.location + range.length;
}
static inline BOOL NSEqualRanges(NSRange a, NSRange b) {
    return a.location == b.location && a.length == b.length;
}
static inline BOOL NSLocationInRange(NSUInteger location, NSRange range) {
    return location >= range.location && location - range.location < range.length;
}
FOUNDATION_EXPORT NSRange NSUnionRange(NSRange a, NSRange b);
FOUNDATION_EXPORT NSRange NSIntersectionRange(NSRange a, NSRange b);
#ifdef __OBJC__
@class NSString;
FOUNDATION_EXPORT NSRange NSRangeFromString(NSString *string);
FOUNDATION_EXPORT NSString *NSStringFromRange(NSRange range);
#endif
