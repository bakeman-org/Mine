/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int main(void) {
    @autoreleasepool {
        const unsigned char bytes[] = {0, 1, 2, 0, 255};
        NSMutableData *data = [NSMutableData dataWithBytes:bytes length:5];
        NSData *snapshot = [data copy];
        [data appendData:data];
        CHECK(data.length == 10 && !memcmp((const char *)data.bytes + 5, bytes, 5));
        [data replaceBytesInRange:NSMakeRange(1, 3)
                        withBytes:(const unsigned char *)data.bytes + 3
                           length:4];
        CHECK(data.length == 11 && snapshot.length == 5 && !memcmp(snapshot.bytes, bytes, 5));
        NSString *b64 = [snapshot base64EncodedStringWithOptions:0];
        CHECK([b64 isEqual:@"AAECAP8="]);
        CHECK([[[NSData alloc] initWithBase64EncodedString:b64 options:0] isEqual:snapshot] &&
              ![[NSData alloc] initWithBase64EncodedString:@"QQ=x" options:0]);
        char path[] = "/tmp/mine-data-XXXXXX";
        int fd = mkstemp(path);
        CHECK(fd >= 0);
        close(fd);
        NSString *file = [NSString stringWithUTF8String:path];
        NSError *error = nil;
        CHECK([snapshot writeToFile:file options:NSDataWritingAtomic error:&error]);
        CHECK(![data writeToFile:file
                         options:NSDataWritingAtomic | NSDataWritingWithoutOverwriting
                           error:&error] &&
              error.code == 516);
        CHECK([[NSData dataWithContentsOfFile:file] isEqual:snapshot]);
        unlink(path);
        error = nil;
        CHECK(![NSData dataWithContentsOfFile:file options:0 error:&error] && error.code == 260 &&
              [error.userInfo[NSFilePathErrorKey] isEqual:file]);
        NSMutableSet *set = [NSSet setWithArray:@[ @2, @4, @2 ]].mutableCopy;
        CHECK(set.count == 2 && [[set member:@4.0] isEqual:@4]);
        [set unionSet:[NSSet setWithObject:@9]];
        [set minusSet:[NSSet setWithObject:@2]];
        CHECK(
            ([[set.allObjects sortedArrayUsingSelector:@selector(compare:)] isEqual:@[ @4, @9 ]]));
        NSMutableIndexSet *indexes =
            [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(100, 100000000)];
        [indexes removeIndexesInRange:NSMakeRange(105, 99999990)];
        [indexes addIndexesInRange:NSMakeRange(102, 2)];
        CHECK(indexes.count == 10 && [indexes indexGreaterThanIndex:104] == 100000095);
        [indexes shiftIndexesStartingAtIndex:100000095 by:-100000000];
        CHECK(indexes.firstIndex == 95 && indexes.lastIndex == 104);
        __block int ranges = 0;
        [indexes enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
          CHECK(r.location == 95 && r.length == 10);
          ranges++;
        }];
        CHECK(ranges == 1);
        NSArray *list = @[ @"b", @"a", @"b" ];
        NSEnumerator *e = list.reverseObjectEnumerator;
        CHECK([[e nextObject] isEqual:@"b"] && ([e.allObjects isEqual:@[ @"a", @"b" ]]));
        NSIndexSet *found =
            [list indexesOfObjectsPassingTest:^BOOL(id value, NSUInteger i, BOOL *stop) {
              return [value isEqual:@"b"];
            }];
        CHECK(([[list objectsAtIndexes:found] isEqual:@[ @"b", @"b" ]]));
        CHECK(([[@[ @"x", @"y" ] componentsJoinedByString:@"/"] isEqual:@"x/y"]));
    }
    puts("foundation-storage:overlap base64 atomic-file errors sets ranges enumerators sort");
    return 0;
}
