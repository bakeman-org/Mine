/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSNumber.h>
#include <string.h>
/* These classes back descriptors emitted in constant data by Apple
 * toolchains. Their payload follows isa directly. They own no heap storage. */
@interface MineLiteralNumber : NSNumber
@end
@implementation MineLiteralNumber
- (instancetype)retain {
    return self;
}
- (oneway void)release {
}
- (instancetype)autorelease {
    return self;
}
- (NSUInteger)retainCount {
    return NSUIntegerMax;
}
- (BOOL)allowsWeakReference {
    return YES;
}
- (BOOL)retainWeakReference {
    return YES;
}
@end
@interface NSConstantDoubleNumber : MineLiteralNumber {
    double _value;
}
@end
@interface NSConstantFloatNumber : MineLiteralNumber {
    float _value;
}
@end
@interface NSConstantIntegerNumber : MineLiteralNumber {
    const char *_encoding;
    uint64_t _value;
}
@end
static void copyNumber(void *out, NSUInteger cap, const void *value, NSUInteger length) {
    if (!out || cap < length)
        mineRaise(NSInvalidArgumentException, @"Number buffer is too small");
    memcpy(out, value, length);
}
@implementation NSConstantDoubleNumber
- (const char *)objCType {
    return @encode(double);
}
- (void)getValue:(void *)out size:(NSUInteger)cap {
    copyNumber(out, cap, &_value, sizeof(_value));
}
@end
@implementation NSConstantFloatNumber
- (const char *)objCType {
    return @encode(float);
}
- (void)getValue:(void *)out size:(NSUInteger)cap {
    copyNumber(out, cap, &_value, sizeof(_value));
}
@end
@implementation NSConstantIntegerNumber
- (const char *)objCType {
    return _encoding;
}
- (void)getValue:(void *)out size:(NSUInteger)cap {
    NSUInteger size;
    NSGetSizeAndAlignment(_encoding, &size, NULL);
    if (size > sizeof(_value))
        mineRaise(NSInvalidArgumentException, @"Invalid literal integer type");
    copyNumber(out, cap, &_value, size);
}
@end
