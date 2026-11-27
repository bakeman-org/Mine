/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
static int calls;
@interface ArchiveNode : NSObject <NSSecureCoding>
@property(copy) NSString *name;
@property(weak) ArchiveNode *parent;
@end
@interface UnsafeArchiveNode : NSObject <NSCoding>
@end
static NSUInteger unsafeInitializations;
@implementation UnsafeArchiveNode
- (instancetype)initWithCoder:(NSCoder *)coder { unsafeInitializations++; return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
@end
@implementation ArchiveNode
+ (BOOL)supportsSecureCoding {
    return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        calls++;
        self.name = [coder decodeObjectOfClass:NSString.class forKey:@"label"];
        self.parent = [coder decodeObjectOfClass:ArchiveNode.class forKey:@"back"];
        CHECK([coder decodeIntegerForKey:@"count"] == 17);
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
}
@end
static NSDictionary *ref(NSUInteger n) {
    return @{@"CF$UID" : @(n)};
}
static NSData *pack(NSArray *records, id root) {
    return [NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver" : @"NSKeyedArchiver",
        @"$version" : @100000,
        @"$objects" : records,
        @"$top" : @{@"root" : root}
    }
                                                      format:NSPropertyListXMLFormat_v1_0
                                                     options:0
                                                       error:NULL];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2) {
            NSError *err = nil;
            NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
            NSSet *allowed =
                [NSSet setWithArray:@[ NSArray.class, NSString.class, ArchiveNode.class ]];
            NSArray *list = [NSKeyedUnarchiver unarchivedObjectOfClasses:allowed
                                                                fromData:data
                                                                   error:&err];
            ArchiveNode *node = list.firstObject;
            CHECK(list.count == 3 && node == list[1] && node.parent == node &&
                  [node.name isEqual:list[2]] && calls == 1);
            puts("foundation-archive:independent binary UIDs shared and cyclic objects");
            return 0;
        }
        NSArray *records = @[
            @"$null",
            @{@"$class" : ref(4),
              @"NS.objects" : @[ ref(2), ref(2), ref(3) ]},
            @{@"$class" : ref(5),
              @"label" : ref(3),
              @"back" : ref(2),
              @"count" : @17},
            @"shared",
            @{@"$classname" : @"NSArray",
              @"$classes" : @[ @"NSArray", @"NSObject" ]},
            @{@"$classname" : @"ArchiveNode",
              @"$classes" : @[ @"ArchiveNode", @"NSObject" ]}
        ];
        NSError *error = nil;
        NSData *data = pack(records, ref(1));
        id denied =
            [NSKeyedUnarchiver unarchivedObjectOfClass:NSArray.class fromData:data error:&error];
        CHECK(!denied && error && calls == 0);
        NSSet *allowed = [NSSet setWithArray:@[ NSArray.class, NSString.class, ArchiveNode.class ]];
        error = nil;
        NSArray *list = [NSKeyedUnarchiver unarchivedObjectOfClasses:allowed
                                                            fromData:data
                                                               error:&error];
        ArchiveNode *node = list.firstObject;
        CHECK(!error && list.count == 3 && list[1] == node && node.parent == node &&
              [node.name isEqual:list[2]] && calls == 1);
        NSKeyedUnarchiver *bad =
            [[NSKeyedUnarchiver alloc] initForReadingFromData:pack(records, ref(40)) error:NULL];
        bad.requiresSecureCoding = NO;
        CHECK(![bad decodeTopLevelObjectForKey:@"root" error:&error] && error.code == 4864);
        [bad finishDecoding];
        CHECK(![bad containsValueForKey:@"root"]);
        CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:NSString.class
                                                 fromData:[NSData data]
                                                    error:&error]);
        NSData *unsafe=pack(@[@"$null",@{@"$class":ref(2)},
            @{@"$classname":@"UnsafeArchiveNode",@"$classes":@[@"UnsafeArchiveNode",@"NSObject"]}],ref(1));
        error=nil;
        CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:UnsafeArchiveNode.class fromData:unsafe error:&error]);
        CHECK(error.code==4864 && unsafeInitializations==0);
        CHECK([error.localizedDescription rangeOfString:@"UnsafeArchiveNode at object 1 (archived name UnsafeArchiveNode)"].location!=NSNotFound);
    }
    puts("foundation-archive:class filtering identity cyclic references invalid archives");
    return 0;
}
