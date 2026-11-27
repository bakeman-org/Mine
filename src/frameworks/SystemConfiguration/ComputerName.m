/* SPDX-License-Identifier: MIT */
#import <Foundation/NSProcessInfo.h>
#include <SystemConfiguration/SystemConfiguration.h>
CFStringRef SCDynamicStoreCopyComputerName(SCDynamicStoreRef store, CFStringEncoding *encoding) {
    (void)store;
    @autoreleasepool {
        NSString *name = [NSProcessInfo processInfo].hostName;
        if (name && encoding) *encoding = kCFStringEncodingUTF8;
        return (CFStringRef)[name copy];
    }
}
