/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Foundation/NSPointerFunctions.h>

@interface NSPointerFunctions : NSObject
@end

@implementation NSPointerFunctions {
    NSPointerFunctionsOptions _options;
    NSPointerFunctionsRetainReleaseFunc _retain, _release;
    NSPointerFunctionsDescriptionFunc _description;
    NSPointerFunctionsEqualFunc _isEqual;
    NSPointerFunctionsHashFunc _hash;
}
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options {
    if ((self = [super init])) {
        _options = options;
        [self configurePersonality:options];
    }
    return self;
}
- (instancetype)initWithPointerFunctions:(NSPointerFunctions *)functions {
    if ((self = [super init])) {
        _options = functions->_options;
        _retain = functions->_retain;
        _release = functions->_release;
        _description = functions->_description;
        _isEqual = functions->_isEqual;
        _hash = functions->_hash;
    }
    return self;
}
- (void)configurePersonality:(NSPointerFunctionsOptions)options {
    // Only the personality bits decide the callback set; the memory and the
    // key/copy bits stay orthogonal.
    switch (options & 0xff) {
    case NSPointerFunctionsObjectPersonality:
        _isEqual = nullptr;
        _hash = nullptr;
        _description = nullptr;
        break;
    case NSPointerFunctionsCStringPersonality:
        _isEqual = [](const void *a, const void *b) { return strcmp((const char *)a, (const char *)b) == 0; };
        _hash = [](const void *item) {
            unsigned result = 0;
            for (const char *p = (const char *)item; *p; ++p) result = result * 31 + (unsigned char)*p;
            return NSUInteger(result);
        };
        _description = nullptr;
        break;
    case NSPointerFunctionsStructPersonality:
        _isEqual = [](const void *a, const void *b) { return memcmp(a, b, sizeof(void *) * 2) == 0; };
        _hash = [](const void *item) { return NSUInteger((uintptr_t)item); };
        break;
    default:
        _isEqual = [](const void *a, const void *b) { return a == b; };
        _hash = [](const void *item) { return NSUInteger((uintptr_t)item); };
        break;
    }
}
- (NSPointerFunctionsOptions)options { return _options; }
- (void)setOptions:(NSPointerFunctionsOptions)options {
    _options = options;
    [self configurePersonality:options];
}
- (NSPointerFunctionsRetainReleaseFunc)retainFunc { return _retain; }
- (void)setRetainFunc:(NSPointerFunctionsRetainReleaseFunc)fn { _retain = fn; }
- (NSPointerFunctionsRetainReleaseFunc)releaseFunc { return _release; }
- (void)setReleaseFunc:(NSPointerFunctionsRetainReleaseFunc)fn { _release = fn; }
- (NSPointerFunctionsDescriptionFunc)descriptionFunc { return _description; }
- (void)setDescriptionFunc:(NSPointerFunctionsDescriptionFunc)fn { _description = fn; }
- (NSPointerFunctionsEqualFunc)isEqualFunc { return _isEqual; }
- (void)setIsEqualFunc:(NSPointerFunctionsEqualFunc)fn { _isEqual = fn; }
- (NSPointerFunctionsHashFunc)hashFunc { return _hash; }
- (void)setHashFunc:(NSPointerFunctionsHashFunc)fn { _hash = fn; }
@end
