/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSUUID.h>
#include <string.h>
@implementation NSUUID {
    unsigned char _uuid[16];
}
+ (instancetype)UUID {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        arc4random_buf(_uuid, sizeof(_uuid));
        _uuid[6] = (_uuid[6] & 15) | 64;
        _uuid[8] = (_uuid[8] & 63) | 128;
    }
    return self;
}
- (instancetype)initWithUUIDBytes:(const unsigned char *)bytes {
    if (!bytes) {
        [self release];
        return nil;
    }
    if ((self = [super init]))
        memcpy(_uuid, bytes, 16);
    return self;
}
static int nibble(unichar c) {
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}
- (instancetype)initWithUUIDString:(NSString *)s {
    if (s.length != 36) {
        [self release];
        return nil;
    }
    unsigned char bytes[16];
    NSUInteger pos = 0;
    for (unsigned i = 0; i < 16; i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10)
            if ([s characterAtIndex:pos++] != '-') {
                [self release];
                return nil;
            }
        int hi = nibble([s characterAtIndex:pos++]), lo = nibble([s characterAtIndex:pos++]);
        if (hi < 0 || lo < 0) {
            [self release];
            return nil;
        }
        bytes[i] = (hi << 4) | lo;
    }
    return [self initWithUUIDBytes:bytes];
}
- (void)getUUIDBytes:(unsigned char *)out {
    if (!out)
        mineRaise(NSInvalidArgumentException, @"Missing UUID buffer");
    memcpy(out, _uuid, 16);
}
- (NSString *)UUIDString {
    char s[37];
    unsigned n = 0;
    const char *digits = "0123456789ABCDEF";
    for (unsigned i = 0; i < 16; i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10)
            s[n++] = '-';
        s[n++] = digits[_uuid[i] >> 4];
        s[n++] = digits[_uuid[i] & 15];
    }
    s[n] = 0;
    return [NSString stringWithUTF8String:s];
}
- (NSComparisonResult)compare:(NSUUID *)other {
    if (!other)
        mineRaise(NSInvalidArgumentException, @"Missing UUID");
    unsigned char b[16];
    [other getUUIDBytes:b];
    int sign = memcmp(_uuid, b, 16);
    return sign < 0 ? NSOrderedAscending : sign > 0 ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSUUID class]] && [self compare:o] == NSOrderedSame;
}
- (NSUInteger)hash {
    NSUInteger left, right;
    memcpy(&left, _uuid, 8);
    memcpy(&right, _uuid + 8, 8);
    return left ^ right;
}
- (NSString *)description {
    return self.UUIDString;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
@end
