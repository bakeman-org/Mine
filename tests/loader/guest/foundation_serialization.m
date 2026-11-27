/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <string.h>
extern char literalIntegerClass __asm__("_OBJC_CLASS_$_NSConstantIntegerNumber");
extern char literalDoubleClass __asm__("_OBJC_CLASS_$_NSConstantDoubleNumber");
static const struct {
    void *isa;
    const char *type;
    uint64_t value;
} integerLiteral = {&literalIntegerClass, "Q", 18446744073709551614ULL};
static const struct {
    void *isa;
    double value;
} floatLiteral = {&literalDoubleClass, 3.125};
static NSData *utf8(NSString *s) {
    return [s dataUsingEncoding:NSUTF8StringEncoding];
}
static void propertyListMutability(void) {
    NSFileManager *manager=NSFileManager.defaultManager;
    NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([manager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSDictionary *value=@{@"items":@[@{@"value":@"text"}]};
    for (NSNumber *kind in @[@100,@200]) {
        NSData *data=[NSPropertyListSerialization dataWithPropertyList:value format:kind.unsignedIntegerValue
                                                              options:0 error:NULL];
        CHECK(data);
        for (NSUInteger option=0;option<=2;++option) {
            NSDictionary *parsed=[NSPropertyListSerialization propertyListWithData:data options:option
                                                                           format:NULL error:NULL];
            BOOL mutableContainers=kind.unsignedIntegerValue==NSPropertyListXMLFormat_v1_0 || option!=0;
            CHECK([parsed isKindOfClass:NSMutableDictionary.class]==mutableContainers);
            CHECK([parsed[@"items"] isKindOfClass:NSMutableArray.class]==mutableContainers);
            CHECK([parsed[@"items"][0] isKindOfClass:NSMutableDictionary.class]==mutableContainers);
            NSDictionary *copied=[parsed copy];
            CHECK(![copied isKindOfClass:NSMutableDictionary.class]);
            BOOL rejected=NO;
            @try { [(NSMutableDictionary *)copied setObject:@1 forKey:@"extra"]; }
            @catch (NSException *exception) { rejected=YES; }
            CHECK(rejected);
        }
        NSString *path=[folder stringByAppendingPathComponent:kind.stringValue];
        CHECK([data writeToFile:path atomically:YES]);
        NSURL *url=[NSURL fileURLWithPath:path];
        for (NSDictionary *parsed in @[[NSMutableDictionary dictionaryWithContentsOfFile:path],
                                      [[NSMutableDictionary alloc] initWithContentsOfFile:path],
                                      [NSMutableDictionary dictionaryWithContentsOfURL:url error:NULL]]) {
            CHECK([parsed isKindOfClass:NSMutableDictionary.class]);
            CHECK([parsed[@"items"] isKindOfClass:NSMutableArray.class]);
            [parsed[@"items"][0] setValue:@7 forKey:@"extra"];
            CHECK([parsed[@"items"][0][@"extra"] isEqual:@7]);
        }
        NSDictionary *plain=[NSDictionary dictionaryWithContentsOfFile:path];
        CHECK([plain isKindOfClass:NSMutableDictionary.class]==
              (kind.unsignedIntegerValue==NSPropertyListXMLFormat_v1_0));
    }
    CHECK([manager removeItemAtPath:folder error:NULL]);
}
static void interchange(NSString *dir) {
    for (NSString *suffix in @[ @"xml", @"bin" ]) {
        NSString *input = [NSString stringWithFormat:@"%@/input.%@", dir, suffix];
        NSPropertyListFormat type = 0;
        NSError *error = nil;
        NSDictionary *root =
            [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:input]
                                                      options:0
                                                       format:&type
                                                        error:&error];
        CHECK(root && [root[@"title"] isEqual:@"桥<&😀"] &&
              [root[@"data"] isEqual:[NSData dataWithBytes:"x\0z" length:3]]);
        CHECK([root[@"date"] timeIntervalSinceReferenceDate] == 36.0 &&
              [root[@"items"][1] unsignedLongLongValue] == 18446744073709551614ULL);
        NSPropertyListFormat output = [suffix isEqual:@"bin"] ? NSPropertyListXMLFormat_v1_0
                                                              : NSPropertyListBinaryFormat_v1_0;
        CHECK(output != type);
        NSString *path =
            [NSString stringWithFormat:@"%@/output.%@", dir,
                                       output == NSPropertyListBinaryFormat_v1_0 ? @"bin" : @"xml"];
        NSData *encoded = [NSPropertyListSerialization dataWithPropertyList:root
                                                                     format:output
                                                                    options:0
                                                                      error:&error];
        CHECK([encoded writeToFile:path atomically:YES]);
    }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        propertyListMutability();
        if (argc == 2) {
            interchange([NSString stringWithUTF8String:argv[1]]);
            puts("foundation-interchange:python-plistlib XML and binary both directions");
            return 0;
        }
        NSNumber *n = (__bridge NSNumber *)(void *)&integerLiteral,
                 *f = (__bridge NSNumber *)(void *)&floatLiteral;
        CHECK(n.unsignedLongLongValue == 18446744073709551614ULL && f.doubleValue == 3.125 &&
              [n isKindOfClass:NSNumber.class]);
        NSError *error = nil;
        NSData *json = utf8(@"{\"z\":false,\"a\":[18446744073709551614,\"\\ud83d\\ude00\",null]}");
        NSMutableDictionary *object =
            [NSJSONSerialization JSONObjectWithData:json
                                            options:NSJSONReadingMutableContainers
                                              error:&error];
        CHECK([object isKindOfClass:NSMutableDictionary.class] && [object[@"a"][0] isEqual:n] &&
              [object[@"a"][1] isEqual:@"😀"] && object[@"a"][2] == NSNull.null);
        object[@"aa"] = @YES;
        NSString *sorted = [[NSString alloc]
            initWithData:[NSJSONSerialization dataWithJSONObject:object
                                                         options:NSJSONWritingSortedKeys
                                                           error:&error]
                encoding:NSUTF8StringEncoding];
        CHECK(
            [sorted isEqual:@"{\"a\":[18446744073709551614,\"😀\",null],\"aa\":true,\"z\":false}"]);
        CHECK(![NSJSONSerialization JSONObjectWithData:utf8(@"[01]") options:0 error:&error] &&
              error.code == 3840);
        CHECK(![NSJSONSerialization JSONObjectWithData:utf8(@"\"\\ud800\"")
                                               options:NSJSONReadingFragmentsAllowed
                                                 error:&error]);
        NSMutableArray *cycle = [NSMutableArray array];
        id pointer = cycle;
        [cycle addObject:pointer];
        CHECK(![NSJSONSerialization isValidJSONObject:cycle]);
        [cycle removeAllObjects];
        NSDictionary *plist = @{
            @"items" : @[ @YES, n, f ],
            @"data" : [NSData dataWithBytes:"\0x" length:2],
            @"key&<>" : @"桥😀"
        };
        for (NSNumber *kind in @[ @100, @200 ]) {
            NSPropertyListFormat format = 0;
            NSData *encoded = [NSPropertyListSerialization dataWithPropertyList:plist
                                                                         format:kind.integerValue
                                                                        options:0
                                                                          error:&error];
            CHECK(encoded &&
                  [[NSPropertyListSerialization propertyListWithData:encoded
                                                             options:0
                                                              format:&format
                                                               error:&error] isEqual:plist] &&
                  format == kind.unsignedIntegerValue);
        }
        NSDictionary *old = [NSPropertyListSerialization
            propertyListWithData:utf8(@"/* table */ \"hello\" = \"w\\U00f6rld\";")
                         options:0
                          format:NULL
                           error:&error];
        CHECK([old[@"hello"] isEqual:@"wörld"]);
        NSData *bad = [NSData dataWithBytes:"bplist00short" length:13];
        CHECK(![NSPropertyListSerialization propertyListWithData:bad
                                                         options:0
                                                          format:NULL
                                                           error:&error] &&
              error.code == 3840);
    }
    puts("foundation-serialization:json plist binary XML openstep cycles numbers unicode");
    return 0;
}
