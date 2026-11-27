/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <string.h>
#define TEST(x)                                                                                    \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "value line %d\n", __LINE__);                                          \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
typedef struct Mixed {
    char prefix;
    union {
        unsigned int n;
        double d;
    } u;
    short a[3];
} Mixed;
_Static_assert(sizeof(NSRect) == 32 && sizeof(NSPoint) == 16 && sizeof(NSRange) == 16,
               "Darwin LP64 layout");
/* Independently construct a standard-key object table. This is a synthetic
 * format fixture, not an archive captured on Darwin. */
static NSData *valueFieldArchive(NSDictionary *fields) {
    NSMutableDictionary *record = [fields mutableCopy];
    record[@"$class"] = @{@"CF$UID":@2};
    return [NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver":@"NSKeyedArchiver", @"$version":@100000,
        @"$top":@{@"root":@{@"CF$UID":@1}},
        @"$objects":@[@"$null", record, @{@"$classname":@"NSValue", @"$classes":@[@"NSValue", @"NSObject"]}]
    } format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
int main(void) {
    @autoreleasepool {
        NSRect r = NSMakeRect(-3, 4, 5, 8);
        TEST([NSStringFromRect(r) isEqual:@"{{-3, 4}, {5, 8}}"]);
        TEST(NSEqualRects(NSRectFromString(NSStringFromRect(r)),r));
        TEST(NSEqualRects(NSRectFromString(@"x=-1.5e2, y=+.25"),NSMakeRect(-150,.25,0,0)));
        TEST(NSEqualRects(NSRectFromString(@"no numbers"),NSZeroRect));
        NSPoint precise=NSMakePoint(.12345678901234567,-.9876543210987654);
        TEST(NSEqualPoints(NSPointFromString(NSStringFromPoint(precise)),precise));
        TEST(NSEqualSizes(NSSizeFromString(NSStringFromSize(NSMakeSize(3.5,7.25))),NSMakeSize(3.5,7.25)));
        TEST(NSEqualRanges(NSRangeFromString(@"{9007199254740993, 42}"),NSMakeRange(9007199254740993ULL,42)));
        TEST(NSEqualRanges(NSRangeFromString(@"single 7"),NSMakeRange(7,0)));
        TEST(NSEqualRanges(NSRangeFromString(nil),NSMakeRange(0,0)));
        NSValue *v = [NSValue valueWithRect:r];
        TEST(!strcmp(v.objCType, "{CGRect={CGPoint=dd}{CGSize=dd}}"));
        TEST(NSEqualRects([v rectValue], r) && [[v copy] isEqual:v]);
        NSRect cut = NSIntersectionRect(r, NSMakeRect(-4, 7, 3, 9));
        TEST(NSEqualRects(cut, NSMakeRect(-3, 7, 2, 5)) && NSContainsRect(r, cut));
        TEST(NSEqualRects(NSUnionRect(r, NSZeroRect), r));
        TEST(!NSIntersectsRect(r, NSOffsetRect(r, 5, 0)));
        TEST(NSPointInRect(r.origin, r) && !NSMouseInRect(r.origin, r, NO) &&
             NSMouseInRect(r.origin, r, YES));
        TEST(NSMouseInRect(NSMakePoint(-3, 12), r, NO) &&
             !NSMouseInRect(NSMakePoint(2, 12), r, NO));
        NSRange wide = NSMakeRange(1ULL << 36, 5);
        TEST(NSEqualRanges([[NSValue valueWithRange:wide] rangeValue], wide));
        TEST(NSLocationInRange(NSMaxRange(wide) - 1, wide) &&
             !NSLocationInRange(NSMaxRange(wide), wide));
        Mixed src = {0};
        src.prefix = 7;
        src.u.d = 3.25;
        src.a[2] = 52;
        NSValue *boxed = [NSValue valueWithBytes:&src objCType:@encode(Mixed)];
        src.u.d = 0;
        struct {
            Mixed value;
            char marker;
        } dest = {0};
        dest.marker = 12;
        [boxed getValue:&dest size:sizeof(dest)];
        TEST(dest.value.prefix == 7 && dest.value.u.d == 3.25 && dest.value.a[2] == 52 &&
             dest.marker == 12);
        NSUInteger n = 0, a = 0;
        const char *next = NSGetSizeAndAlignment(@encode(Mixed), &n, &a);
        TEST(!*next && n == sizeof(Mixed) && a == _Alignof(Mixed));
        NSGetSizeAndAlignment("l", &n, &a);
        TEST(n == 4 && a == 4);
        NSGetSizeAndAlignment(@encode(long), &n, &a);
        TEST(n == sizeof(long) && a == _Alignof(long));
        next = NSGetSizeAndAlignment("r^{Opaque}q", &n, &a);
        TEST(*next == 'q' && n == sizeof(void *) && a == 8);
        TEST([[NSValue valueWithPointer:&src] pointerValue] == &src);
        char guard = 'z';
        BOOL caught = NO;
        @try {
            [boxed getValue:&guard size:1];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSInvalidArgumentException];
        }
        TEST(caught && guard == 'z');
        caught = NO;
        @try {
            (void)v.rangeValue;
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSInvalidArgumentException];
        }
        TEST(caught);
        __weak id weak;
        NSValue *unsafeBox;
        @autoreleasepool {
            id obj = [NSObject new];
            weak = obj;
            unsafeBox = [NSValue valueWithNonretainedObject:obj];
            TEST(unsafeBox.nonretainedObjectValue == obj);
        }
        TEST(weak == nil && unsafeBox != nil);

        // Real secure archiver/unarchiver roundtrip, including an arbitrary
        // padded aggregate and the exact encodings used by affine/3D layers.
        double affine[6] = {1, .25, -.5, 2, -7, 9};
        double transform[16] = {1, 0, 0, .125, 0, 2, 0, 0, 0, 0, 3, -.25, 4, 5, 6, 1};
        NSValue *affineValue = [NSValue valueWithBytes:affine objCType:"{CGAffineTransform=dddddd}"];
        NSValue *transformValue = [NSValue valueWithBytes:transform objCType:"{CATransform3D=dddddddddddddddd}"];
        NSArray *values = @[v, [NSValue valueWithPoint:precise],
            [NSValue valueWithSize:NSMakeSize(3.5, 7.25)], [NSValue valueWithRange:wide],
            boxed, affineValue, transformValue];
        NSError *error = nil;
        NSData *encoded = [NSKeyedArchiver archivedDataWithRootObject:values requiringSecureCoding:YES error:&error];
        TEST(encoded && !error && [NSValue supportsSecureCoding]);
        NSArray *restored = [NSKeyedUnarchiver unarchivedObjectOfClasses:
            [NSSet setWithObjects:NSArray.class, NSValue.class, nil] fromData:encoded error:&error];
        TEST(restored.count == values.count && !error);
        for (NSUInteger i = 0; i < values.count; ++i) {
            TEST(!strcmp([restored[i] objCType], [values[i] objCType]));
            TEST([restored[i] isEqualToValue:values[i]]);
        }
        NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:encoded options:0 format:NULL error:NULL];
        BOOL hasValueClass = NO;
        for (id entry in plist[@"$objects"]) if ([entry isKindOfClass:NSDictionary.class]) {
            NSString *name = entry[@"$classname"];
            if ([name isEqual:@"NSValue"]) hasValueClass = YES;
            TEST(![name isEqual:@"MineBoxedValue"]);
            if ([entry[@"NS.special"] integerValue] == 4)
                TEST(entry[@"NS.rangeval.location"] && entry[@"NS.rangeval.length"]);
        }
        TEST(hasValueClass);

        NSArray *fields = @[
            @{@"NS.special":@1, @"NS.pointval":@"{-2.5, 7.25}"},
            @{@"NS.special":@2, @"NS.sizeval":@"{3.5, 9.25}"},
            @{@"NS.special":@3, @"NS.rectval":@"{{-1.5, 2.25}, {30, 40}}"},
            @{@"NS.special":@4, @"NS.rangeval.location":@9007199254740993ULL, @"NS.rangeval.length":@17}
        ];
        NSArray *expected = @[[NSValue valueWithPoint:NSMakePoint(-2.5, 7.25)],
            [NSValue valueWithSize:NSMakeSize(3.5, 9.25)],
            [NSValue valueWithRect:NSMakeRect(-1.5, 2.25, 30, 40)],
            [NSValue valueWithRange:NSMakeRange(9007199254740993ULL, 17)]];
        for (NSUInteger i = 0; i < fields.count; ++i) {
            error = nil;
            NSValue *value = [NSKeyedUnarchiver unarchivedObjectOfClass:NSValue.class
                fromData:valueFieldArchive(fields[i]) error:&error];
            TEST(value && !error && [value isEqualToValue:expected[i]]);
        }
        NSArray *invalidFields = @[
            @{@"NS.special":@99}, @{@"NS.special":@3},
            @{@"NS.special":@1, @"NS.pointval":@"not a point"},
            @{@"Mine.objCType":@"[bad]", @"Mine.bytes":[NSData dataWithBytes:"12345678" length:8]},
            @{@"Mine.objCType":@"q", @"Mine.bytes":[NSData dataWithBytes:"x" length:1]},
            @{@"Mine.objCType":@"q"}
        ];
        for (NSDictionary *invalid in invalidFields) {
            error = nil;
            NSValue *value = [NSKeyedUnarchiver unarchivedObjectOfClass:NSValue.class
                fromData:valueFieldArchive(invalid) error:&error];
            TEST(!value && error);
        }
    }
    puts("foundation-values:darwin-types aggregate-layout struct-return hit-edges boxed-bytes "
         "bounds");
    return 0;
}
