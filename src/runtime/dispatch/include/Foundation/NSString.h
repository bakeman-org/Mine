/* SPDX-License-Identifier: MIT
 * Private compile declarations for upstream optional diagnostic formatting.
 * No NSString implementation is supplied by this private build header. */
#ifndef MINE_DISPATCH_NSSTRING_DECLARATIONS_H
#define MINE_DISPATCH_NSSTRING_DECLARATIONS_H
#include <objc/NSObject.h>
typedef NSUInteger NSStringEncoding;
typedef NSUInteger NSStringEncodingConversionOptions;
typedef struct _NSRange {
    NSUInteger location, length;
} NSRange;
static inline NSRange NSMakeRange(NSUInteger location, NSUInteger length) {
    return (NSRange){location, length};
}
enum { NSUTF8StringEncoding = 4 };
@interface NSString : NSObject
+ (instancetype)stringWithUTF8String:(const char *)string;
+ (instancetype)stringWithFormat:(NSString *)format, ...;
- (NSUInteger)length;
- (BOOL)getBytes:(void *)buffer
         maxLength:(NSUInteger)maximum
        usedLength:(NSUInteger *)used
          encoding:(NSStringEncoding)encoding
           options:(NSStringEncodingConversionOptions)options
             range:(NSRange)range
    remainingRange:(NSRange *)remaining;
@end
#endif
