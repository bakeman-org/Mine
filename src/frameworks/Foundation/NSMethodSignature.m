/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSMethodSignature.h>
#import <Foundation/NSValue.h>
#include <string.h>

static BOOL digit(char c) {
    return c >= '0' && c <= '9';
}
static NSUInteger readOffset(const char **p) {
    NSUInteger n = 0;
    if (**p == '+' || **p == '-')
        (*p)++;
    while (digit(**p)) {
        NSUInteger d = (NSUInteger)(*(*p)++ - '0');
        if (n > (NSUIntegerMax - d) / 10)
            mineRaise(NSInvalidArgumentException, @"Invalid method offset");
        n = n * 10 + d;
    }
    return n;
}
@implementation NSMethodSignature {
    char *_names;
    const char **_types;
    NSUInteger _count, _frame, _resultSize;
}
- (instancetype)mineInitWithTypes:(const char *)types {
    if (!(self = [super init]))
        return nil;
    @try {
        NSUInteger length = strlen(types);
        /* Each standalone type needs its own terminating NUL. */
        _names = mineAlloc(length + 1, 2);
        _types = mineAlloc(length + 1, sizeof(*_types));
        char *dst = _names;
        BOOL encodedFrame = NO;
        for (const char *p = types; *p;) {
            NSUInteger n, align;
            const char *end = NSGetSizeAndAlignment(p, &n, &align);
            NSUInteger bytes = (NSUInteger)(end - p);
            _types[_count++] = dst;
            memcpy(dst, p, bytes);
            dst[bytes] = 0;
            dst += bytes + 1;
            p = end;
            BOOL hasOffset = digit(*p) || *p == '+' || *p == '-';
            NSUInteger offset = hasOffset ? readOffset(&p) : 0;
            if (_count == 1) {
                _resultSize = n;
                encodedFrame = hasOffset;
                _frame = offset;
            } else if (!encodedFrame) {
                /* Clang's Darwin method encoding reserves at least an int
                 * slot for a scalar argument (e.g. v20@0:8c16). */
                if (n < sizeof(int))
                    n = sizeof(int);
                if (n > NSUIntegerMax - _frame)
                    mineRaise(NSInvalidArgumentException, @"Method arguments are too large");
                _frame += n;
            }
        }
    } @catch (id e) {
        [self release];
        @throw;
    }
    return self;
}
+ (NSMethodSignature *)signatureWithObjCTypes:(const char *)types {
    if (!types || !*types)
        return nil;
    return [[[self alloc] mineInitWithTypes:types] autorelease];
}
- (NSUInteger)numberOfArguments {
    return _count ? _count - 1 : 0;
}
- (const char *)methodReturnType {
    return _count ? _types[0] : NULL;
}
- (NSUInteger)methodReturnLength {
    return _resultSize;
}
- (NSUInteger)frameLength {
    return _frame;
}
- (const char *)getArgumentTypeAtIndex:(NSUInteger)i {
    if (i >= self.numberOfArguments)
        mineRaise(NSInvalidArgumentException, @"No such method argument");
    return _types[i + 1];
}
- (BOOL)isOneway {
    const char *p = self.methodReturnType;
    while (p && *p && strchr("rnNoORV", *p))
        if (*p++ == 'V')
            return YES;
    return NO;
}
- (void)dealloc {
    free(_types);
    free(_names);
    [super dealloc];
}
@end
