/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <CoreFoundation/CFBundle.h>
#include <unistd.h>
int main(void) {
    @autoreleasepool {
        NSArray *versions=@[@"2.5.3d5",@"1.2a7",@"10.4.9b255",@"99.9.9fc1",@"76.5.4",@"3",@"0.1",@0x123480ffU,
            @"3.0.24",@"100.1",@"1.2.3b256",@"1.2.3a0",@"1.2.3x5",@"1..2",@"1.2.3.4",@"",@-1];
        uint32_t expected[]={0x02532005U,0x01204007U,0x104960ffU,0x99998001U,0x76548000U,0x03008000U,0x00108000U,0x123480ffU,
            0,0,0,0,0,0,0,0,0};
        NSString *root=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"mine-cf-bundle-%d",getpid()]];
        NSFileManager *files=NSFileManager.defaultManager;
        for(NSUInteger i=0;i<=versions.count;i++) {
            NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"v%lu.bundle",(unsigned long)i]];
            NSString *contents=[path stringByAppendingPathComponent:@"Contents"];
            CHECK([files createDirectoryAtPath:contents withIntermediateDirectories:YES attributes:nil error:NULL]);
            NSDictionary *info=i<versions.count ? @{@"CFBundleVersion":versions[i]} : @{};
            NSData *plist=[NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
            CHECK([plist writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES]);
            NSBundle *bundle=[NSBundle bundleWithPath:path];CHECK(bundle);
            CHECK(CFBundleGetVersionNumber((CFBundleRef)bundle)==(i<versions.count ? expected[i] : 0));
        }
        CHECK([files removeItemAtPath:root error:NULL]);
    }
    puts("cf-bundle:real plist versions BCD stages numeric values and invalid formats");return 0;
}
