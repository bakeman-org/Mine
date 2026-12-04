/* SPDX-License-Identifier: MIT -- not part of the installed public SDK. */
#pragma once
#import <Foundation/NSException.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
@class NSError;
@class NSEnumerator;
@class NSInputStream, NSOutputStream;
__attribute__((visibility("hidden")))
BOOL mineStreamsTakeConnectedSocket(int fd, NSInputStream **input, NSOutputStream **output);
FOUNDATION_EXPORT void mineFileError(NSError **error, NSString *path, int status, BOOL writing);
FOUNDATION_EXPORT NSEnumerator *mineCollectionObjectEnumerator(id collection);
FOUNDATION_EXPORT void mineSetDistributedNotificationApplicationSuspended(BOOL suspended);
static inline __attribute__((noreturn)) void mineRaise(NSExceptionName name, NSString *reason) {
    if (getenv("MINE_TRACE_EXCEPTIONS"))
        fprintf(stderr, "mine: raise %s: %s\n", [name UTF8String] ?: "NSException",
                [reason UTF8String] ?: "(null)");
    @throw [NSException exceptionWithName:name reason:reason userInfo:nil];
}
static inline void mineCheckRange(NSRange r, NSUInteger count) {
    if (r.location > count || r.length > count - r.location)
        mineRaise(NSRangeException, @"Range is outside the object");
}
static inline void *mineAlloc(NSUInteger n, NSUInteger size) {
    if (size && n > SIZE_MAX / size)
        mineRaise(NSMallocException, @"Size exceeds address space");
    void *result = malloc(n && size ? n * size : 1);
    if (!result)
        mineRaise(NSMallocException, @"Allocation failed");
    return result;
}

FOUNDATION_EXPORT NSString *mineUserXDGBase(BOOL cache, BOOL expand, BOOL *usesXDG);
FOUNDATION_EXPORT void mineTextBreaks(const unichar *text, int32_t length, uint8_t *breaks);
