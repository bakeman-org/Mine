/* SPDX-License-Identifier: MIT */
#import <IOKit/IOKitLib.h>
#import <Foundation/NSDictionary.h>
#include "cocoa_check.h"
#include <dlfcn.h>
#include <string.h>

int main(void) {
    @autoreleasepool {
        CHECK(kIOMasterPortDefault == MACH_PORT_NULL);
        NSMutableDictionary *provider = (NSMutableDictionary *)IOServiceMatching("IOMedia");
        NSMutableDictionary *bsd = (NSMutableDictionary *)IOBSDNameMatching(kIOMasterPortDefault, 0, "disk\216");
        CHECK(provider.count == 1 && !strcmp([provider[@"IOProviderClass"] UTF8String], "IOMedia"));
        CHECK(bsd.count == 1 && !strcmp([bsd[@"BSD Name"] UTF8String], "diské"));
        CHECK(!IOBSDNameMatching(kIOMasterPortDefault, 0, NULL));
        [provider release];
        [bsd release];
    }
    puts("iokit:retained matching dictionaries and MacRoman BSD names");
    return 0;
}
