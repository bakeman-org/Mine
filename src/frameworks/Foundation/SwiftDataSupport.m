/* SPDX-License-Identifier: MIT -- delegates to Mine's existing real NSData/System. */
#import <Foundation/MineDataShims.h>
#import <mach/mach.h>
#include <stdint.h>
const MineDataDeallocator MineDataDeallocatorVM = ^(void *memory, NSInteger count) {
    vm_deallocate(mach_task_self(), (vm_address_t)(uintptr_t)memory, (vm_size_t)count);
};
const MineDataDeallocator MineDataDeallocatorUnmap = ^(void *memory, NSInteger count) {
    munmap(memory, (size_t)count);
};
const MineDataDeallocator MineDataDeallocatorFree = ^(void *memory, NSInteger count) {
    (void)count;
    free(memory);
};
const NSDataDeallocator NSDataDeallocatorVM = MineDataDeallocatorVM;
const NSDataDeallocator NSDataDeallocatorUnmap = MineDataDeallocatorUnmap;
const NSDataDeallocator NSDataDeallocatorFree = MineDataDeallocatorFree;

NSUInteger NSPageSize(void) { return (NSUInteger)getpagesize(); }
NSUInteger NSRoundDownToMultipleOfPageSize(NSUInteger bytes) { return bytes - bytes % NSPageSize(); }
NSUInteger NSRoundUpToMultipleOfPageSize(NSUInteger bytes) {
    NSUInteger page = NSPageSize(), remainder = bytes % page;
    return remainder ? bytes + (page - remainder) : bytes;
}
void NSCopyMemoryPages(const void *source, void *destination, NSUInteger count) {
    if (count) memmove(destination, source, count);
}
_Bool MineDataIsCompact(NSData *data) {
    __block BOOL compact = YES;
    NSUInteger length = data.length;
    [data enumerateByteRangesUsingBlock:^(const void *bytes, NSRange range, BOOL *stop) {
        (void)bytes;
        if (range.location != 0 || range.length != length)
            compact = NO;
        *stop = YES;
    }];
    return compact != NO;
}
NSInteger MineDataPageSize(void) { return (NSInteger)NSPageSize(); }
NSInteger MineDataRoundDown(NSInteger count) {
    NSInteger page = MineDataPageSize();
    return count - count % page;
}
NSInteger MineDataRoundUp(NSInteger count) {
    NSInteger page = MineDataPageSize();
    return count / page * page + (count % page ? page : 0);
}
void MineDataCopyPages(const void *from, void *to, NSInteger count) {
    NSCopyMemoryPages(from,to,(NSUInteger)count);
}
_Bool MineDataWrite(NSData *data, NSURL *url, NSDataWritingOptions options, NSError **error) {
    return [data writeToURL:url options:options error:error] != NO;
}
