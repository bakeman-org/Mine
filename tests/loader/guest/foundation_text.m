/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

@interface Route : NSProxy {
    id _destination;
}
+ (instancetype)proxy:(id)destination;
@end
@implementation Route
+ (instancetype)proxy:(id)object {
    Route *r = [self alloc];
    r->_destination = object;
    return r;
}
- (id)forwardingTargetForSelector:(SEL)s {
    return _destination;
}
@end
int main(void) {
    @autoreleasepool {
        CHECK([@"e\u0301" compare:@"é"] == NSOrderedSame &&
              [@"e\u0301" compare:@"é" options:NSLiteralSearch] != NSOrderedSame);
        NSRange found =
            [@"a e\u0301😀 É" rangeOfString:@"é"
                                    options:NSBackwardsSearch | NSCaseInsensitiveSearch];
        CHECK(found.location == 7 && found.length == 1);
        found = [@"abcdef12345x" rangeOfString:@"[0-9]+" options:NSRegularExpressionSearch];
        CHECK(NSEqualRanges(found, NSMakeRange(6, 5)));
        CHECK([@"é".decomposedStringWithCanonicalMapping isEqual:@"e\u0301"]);
        NSLocale *tr = [NSLocale localeWithLocaleIdentifier:@"tr_TR"];
        CHECK([tr.languageCode isEqual:@"tr"] && [tr.countryCode isEqual:@"TR"]);
        CHECK([[@"i" uppercaseStringWithLocale:tr] isEqual:@"İ"] &&
              [@"file10" compare:@"file2" options:NSNumericSearch] == NSOrderedDescending);
        CHECK([@"élève".localizedUppercaseString isEqual:@"ÉLÈVE"] &&
              [@"ÉLÈVE".localizedLowercaseString isEqual:@"élève"] &&
              [@"élève".localizedCapitalizedString isEqual:@"Élève"]);
        BOOL turkic=[NSLocale.currentLocale.languageCode isEqual:@"tr"] ||
                    [NSLocale.currentLocale.languageCode isEqual:@"az"];
        CHECK([@"i".localizedUppercaseString isEqual:turkic ? @"İ" : @"I"] &&
              [@"I".localizedLowercaseString isEqual:turkic ? @"ı" : @"i"]);
        CHECK(([[NSString stringWithFormat:@"%2$@:%1$04ld:%3$.2f", 19L, @"桥", 2.5]
            isEqual:@"桥:0019:2.50"]));
        CHECK(([[NSString stringWithFormat:@"(%*.*f) %% %C", 6, 2, 3.5, (unichar)0x00e9]
            isEqual:@"(  3.50) % é"]));
        NSMutableString *text = [@"a..a." mutableCopy];
        CHECK([text replaceOccurrencesOfString:@"a"
                                    withString:@"aa"
                                       options:NSLiteralSearch
                                         range:NSMakeRange(0, text.length)] == 2);
        CHECK(([[text componentsSeparatedByString:@"."] isEqual:@[ @"aa", @"", @"aa", @"" ]]));
        NSUUID *one = NSUUID.UUID,
               *same = [[NSUUID alloc] initWithUUIDString:one.UUIDString.lowercaseString];
        unsigned char b[16];
        [one getUUIDBytes:b];
        CHECK((b[6] >> 4) == 4 && (b[8] & 0xc0) == 0x80 && [one isEqual:same] &&
              ![[NSUUID alloc] initWithUUIDString:@"bad"]);
        CHECK(NSClassFromString(@"NSString") == NSString.class &&
              NSSelectorFromString(@"length") == @selector(length));
        @autoreleasepool {
            Route *proxy = [Route proxy:@"abc"];
            CHECK(proxy.isProxy && class_getSuperclass(NSProxy.class) == Nil);
            CHECK([(NSString *)(id)proxy length] == 3 &&
                  [proxy respondsToSelector:@selector(isProxy)]);
        }
    }
    puts("foundation-text:unicode formats regex locale uuid root-proxy");
    return 0;
}
