/* SPDX-License-Identifier: MIT -- memory input streams retain their actual buffer owner. */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSData.h>
#import <Foundation/NSStream.h>
#import "CFPrivate.h"

CFReadStreamRef CFReadStreamCreateWithBytesNoCopy(CFAllocatorRef allocator, const UInt8 *bytes,
                                                CFIndex length, CFAllocatorRef bytesDeallocator) {
    if (!mineCFSystemAllocator(allocator) || length < 0 || (!bytes && length)) return NULL;
    /* A copied Block owns the allocator object until the backing NSData dies.
       NSData's immutable copy is retained by NSInputStream without copying bytes. */
    id owner = (id)(bytesDeallocator ?: CFAllocatorGetDefault());
    NSData *data = [[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length
                                         deallocator:^(void *storage, NSUInteger size) {
        (void)size;
        CFAllocatorDeallocate((CFAllocatorRef)owner, storage);
    }];
    if (!data) return NULL;
    NSInputStream *stream = [[NSInputStream alloc] initWithData:data];
    [data release];
    return (CFReadStreamRef)stream;
}
