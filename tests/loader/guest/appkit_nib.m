/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface NibOwner : NSObject
@property(retain) NSButton *go;
@property NSInteger fires, awakeCount;
@end
@implementation NibOwner
- (void)clicked:(id)sender {
    CHECK(sender == self.go);
    self.fires++;
}
- (void)awakeFromNib {
    CHECK(self.go && self.go.target == self);
    self.awakeCount++;
}
@end
static NSDictionary *ref(NSUInteger n) {
    return @{@"CF$UID" : @(n)};
}
static NSData *model(void) {
    // Independently constructed keyed nib with a file owner, control and two connectors.
    NSMutableArray *objects = [NSMutableArray arrayWithArray:@[
        @"$null",
        @{
            @"$class" : ref(10),
            @"NSRoot" : ref(2),
            @"NSTopLevelObjects" : ref(4),
            @"NSConnections" : ref(5)
        },
        @{@"$class" : ref(11), @"NSClassName" : @"NibOwner"},
        @{
            @"$class" : ref(12),
            @"NSFrame" : @"{{3, 6}, {80, 24}}",
            @"NSTag" : @41,
            @"NSCell" : ref(9)
        },
        @{@"$class" : ref(13),
          @"NS.objects" : @[ ref(3) ]},
        @{@"$class" : ref(13),
          @"NS.objects" : @[ ref(6), ref(7) ]},
        @{@"$class" : ref(14), @"NSSource" : ref(2), @"NSDestination" : ref(3), @"NSLabel" : @"go"},
        @{
            @"$class" : ref(15),
            @"NSSource" : ref(3),
            @"NSDestination" : ref(2),
            @"NSLabel" : @"clicked:"
        },
        @"Go", @{@"$class" : ref(16), @"NSContents" : ref(8)}
    ]];
    for (NSString *cls in @[
             @"NSIBObjectData", @"NSCustomObject", @"NSButton", @"NSArray", @"NSNibOutletConnector",
             @"NSNibControlConnector", @"NSButtonCell"
         ])
        [objects addObject:@{@"$classname" : cls, @"$classes" : @[ cls, @"NSObject" ]}];
    return [NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver" : @"NSKeyedArchiver",
        @"$version" : @100000,
        @"$objects" : objects,
        @"$top" : @{@"IB.objectdata" : ref(1)}
    }
                                                      format:NSPropertyListXMLFormat_v1_0
                                                     options:0
                                                       error:NULL];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSData *data = argc == 2
                           ? [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]]
                           : model();
        NSNib *nib = [[NSNib alloc] initWithNibData:data bundle:nil];
        NibOwner *owner = [NibOwner new];
        NSArray *top = nil;
        CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count == 1 && owner.go == top.firstObject && owner.awakeCount == 1);
        CHECK(owner.go.tag == 41 && [owner.go.title isEqual:@"Go"] &&
              NSEqualRects(owner.go.frame, NSMakeRect(3, 6, 80, 24)));
        [owner.go performClick:nil];
        CHECK(owner.fires == 1);
        NibOwner *other = [NibOwner new];
        NSArray *top2 = nil;
        CHECK([nib instantiateWithOwner:other topLevelObjects:&top2]);
        CHECK(other.go != owner.go && other.go.target == other);
        NSNib *broken = [[NSNib alloc] initWithNibData:[data subdataWithRange:NSMakeRange(0, 8)]
                                                bundle:nil];
        CHECK(![broken instantiateWithOwner:owner topLevelObjects:&top2] && !top2);
        if (argc == 2) {
            puts("appkit-nib:independent v1 tables owner outlet action and views");
            return 0;
        }
    }
    puts("appkit-nib:keyed nib real controls outlets actions awakening independent instances");
    return 0;
}
