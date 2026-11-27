/* SPDX-License-Identifier: MIT -- no network daemon is required by this probe. */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
@interface BroadcastReceiver : NSObject { @public NSUInteger calls; id value; }
- (void)ping;
- (void)accept:(id)object;
@end
@implementation BroadcastReceiver
- (void)ping { calls++; }
- (void)accept:(id)object { calls++; value = object; }
@end
int main(void) {
    @autoreleasepool {
        BroadcastReceiver *first = [BroadcastReceiver new], *second = [BroadcastReceiver new];
        NSArray *receivers = @[first, second];
        [receivers makeObjectsPerformSelector:@selector(ping)];
        [receivers makeObjectsPerformSelector:@selector(accept:) withObject:@"payload"];
        CHECK(first->calls == 2 && second->calls == 2);
        CHECK([first->value isEqual:@"payload"] && [second->value isEqual:@"payload"]);
        BOOL caught = NO;
        @try { [receivers makeObjectsPerformSelector:NULL]; }
        @catch (NSException *error) { caught = [error.name isEqual:NSInvalidArgumentException]; }
        CHECK(caught);
        [first release]; [second release];

        const unsigned char binary[] = {0, '=', 255};
        NSDictionary *record = @{
            @"binary": [NSData dataWithBytes:binary length:sizeof(binary)],
            @"path": [NSData dataWithBytes:"/" length:1]
        };
        NSData *wire = [NSNetService dataFromTXTRecordDictionary:record];
        CHECK(wire && [[NSNetService dictionaryFromTXTRecordData:wire] isEqual:record]);
        const unsigned char truncated[] = {3, 'a'};
        CHECK(![NSNetService dictionaryFromTXTRecordData:[NSData dataWithBytes:truncated length:2]]);
        CHECK(![NSNetService dataFromTXTRecordDictionary:@{@"bad": @"not data"}]);

        NSMutableString *name = [NSMutableString stringWithString:@"Original"];
        NSNetService *service = [[NSNetService alloc] initWithDomain:@"local."
            type:@"_mineprobe._tcp." name:name];
        [name appendString:@" changed"];
        CHECK([service.name isEqual:@"Original"] && [service.domain isEqual:@"local."]);
        CHECK([service.type isEqual:@"_mineprobe._tcp."] && service.port == -1);
        CHECK(!service.hostName && !service.addresses && !service.TXTRecordData);
        [service stop]; [service release];
    }
    puts("foundation-netservices:TXT binary defaults copied identity array broadcasts");
    return 0;
}
