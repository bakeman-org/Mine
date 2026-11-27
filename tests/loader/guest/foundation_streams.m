/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
@interface ShortWriter : NSOutputStream
@end
@implementation ShortWriter
- (NSInteger)write:(const uint8_t *)b maxLength:(NSUInteger)n {
    return [super write:b maxLength:n > 2 ? 2 : n];
}
@end
int main(void) {
    @try {
        @autoreleasepool {
            ShortWriter *out = [[ShortWriter alloc] initToMemory];
            [out open];
            NSDictionary *value = @{@"name" : @"桥🌉", @"values" : @[ @1, @2 ]};
            NSError *err = nil;
            NSInteger count = [NSJSONSerialization writeJSONObject:value
                                                          toStream:out
                                                           options:0
                                                             error:&err];
            CHECK(!err && count > 4);
            NSData *bytes = [out propertyForKey:NSStreamDataWrittenToMemoryStreamKey];
            CHECK(bytes.length == (NSUInteger)count);
            [out close];
            CHECK(out.streamStatus == NSStreamStatusClosed);
            NSInputStream *input = [NSInputStream inputStreamWithData:bytes];
            [input open];
            uint8_t *span = NULL;
            NSUInteger available = 0;
            CHECK([input getBuffer:&span length:&available] && available == bytes.length &&
                  !memcmp(span, bytes.bytes, bytes.length));
            CHECK([[NSJSONSerialization JSONObjectWithStream:input options:0
                                                       error:&err] isEqual:value] &&
                  input.streamStatus == NSStreamStatusAtEnd);
            uint8_t limited[4] = {};
            NSOutputStream *bound = [NSOutputStream outputStreamToBuffer:limited capacity:4];
            [bound open];
            CHECK(![NSJSONSerialization writeJSONObject:value
                                               toStream:bound
                                                options:0
                                                  error:&err] &&
                  err && bound.streamStatus == NSStreamStatusAtEnd);
            char temp[] = "/tmp/mine-streams-XXXXXX";
            int fd = mkstemp(temp);
            CHECK(fd >= 0);
            close(fd);
            NSString *path = [NSString stringWithUTF8String:temp];
            NSURL *url = [NSURL fileURLWithPath:path];
            NSOutputStream *file = [NSOutputStream outputStreamWithURL:url append:NO];
            [file open];
            CHECK([file write:(const uint8_t *)"abc" maxLength:3] == 3);
            [file close];
            file = [NSOutputStream outputStreamToFileAtPath:path append:YES];
            [file open];
            CHECK([[file propertyForKey:NSStreamFileCurrentOffsetKey] intValue] == 3 &&
                  [file write:(const uint8_t *)"d" maxLength:1] == 1);
            [file close];
            input = [NSInputStream inputStreamWithURL:url];
            [input open];
            CHECK([input setProperty:@2 forKey:NSStreamFileCurrentOffsetKey]);
            char part[4] = {};
            CHECK([input read:(uint8_t *)part maxLength:4] == 2 && !strcmp(part, "cd") &&
                  ![input read:(uint8_t *)part maxLength:1]);
            [input close];
            NSURL *foreign =
                [NSURL URLWithString:[@"file://remote.example" stringByAppendingString:path]];
            CHECK(!foreign.fileSystemRepresentation && ![NSInputStream inputStreamWithURL:foreign]);
            CHECK(![NSFileHandle fileHandleForReadingFromURL:foreign error:NULL] &&
                  ![NSData dataWithContentsOfURL:foreign]);
            NSArray *list = @[ @"x", @3 ];
            CHECK([list writeToFile:path atomically:YES]);
            err = nil;
            CHECK([[NSArray arrayWithContentsOfURL:url error:&err] isEqual:list] && !err);
            CHECK(![NSDictionary dictionaryWithContentsOfURL:url error:&err] && err.code == 3840);
            CHECK(unlink(temp) == 0);
            err = nil;
            CHECK(![NSArray arrayWithContentsOfURL:url error:&err] && err);
            NSString *accent = [NSString stringWithCString:"\xe9"
                                                  encoding:NSISOLatin1StringEncoding];
            CHECK([accent isEqual:@"é"] &&
                  [accent cStringUsingEncoding:NSASCIIStringEncoding] == NULL);
            const unsigned char be[] = {0, 65, 0, 0};
            CHECK([[NSString stringWithCString:(const char *)be
                                      encoding:NSUTF16BigEndianStringEncoding] isEqual:@"A"]);
            const char *wide = [@"A🌉" cStringUsingEncoding:NSUTF16LittleEndianStringEncoding];
            CHECK(wide && wide[6] == 0 && wide[7] == 0);
            char *owned = malloc(3);
            memcpy(owned, "yes", 3);
            CHECK([[[NSString alloc] initWithBytesNoCopy:owned
                                                  length:3
                                                encoding:NSUTF8StringEncoding
                                            freeWhenDone:YES] isEqual:@"yes"]);
            CHECK([@"A🌉" maximumLengthOfBytesUsingEncoding:NSUTF8StringEncoding] >=
                  [@"A🌉" lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
            CHECK(([[@"/tmp" stringsByAppendingPaths:@[ @"a", @"b/c" ]]
                isEqual:@[ @"/tmp/a", @"/tmp/b/c" ]]));
            CHECK([@"a2b3" rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet
                                           options:NSBackwardsSearch]
                      .location == 3);
            NSSet *keys =
                [@{@"one" : @1,
                   @"two" : @2} keysOfEntriesWithOptions:0
                    passingTest:^BOOL(id k, id v, BOOL *stop) {
                      return [v intValue] > 1;
                    }];
            CHECK(([keys isEqual:[NSSet setWithObject:@"two"]]));
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("foundation-streams:short JSON writes buffers files plist errors C strings local URL "
         "scope");
    return 0;
}
