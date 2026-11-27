/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/NSNib.h>
#import <AppKit/NSNibConnector.h>
#import "../../../src/frameworks/Foundation/MineArchive.h"
#import <objc/runtime.h>
#include <stdint.h>
#include <string.h>
#include <time.h>

// Independently authored keyed plist: no application, window, or display setup.
static id ref(NSUInteger n) { return @{ @"CF$UID": @(n) }; }
static id add(NSMutableArray *objects, id value) {
    id result = ref(objects.count);
    [objects addObject:value];
    return result;
}
static id type(NSMutableArray *objects, NSString *name) {
    return add(objects, @{ @"$classname": name, @"$classes": @[name, @"NSObject"] });
}
static NSData *plist(NSMutableArray *objects, id root) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver": @"NSKeyedArchiver", @"$version": @100000,
        @"$objects": objects, @"$top": @{ @"IB.objectdata": root }
    } format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    CHECK(data);
    return data;
}

static NSUInteger live, created, destroyed, expectedLive;
static NSUInteger awakes[100], decoded[100], trace[32], traceCount;
static NSUInteger aliasInitializations, aliasReplacements, connections, connectorAwakes, graphAwakes;
static NSUInteger equalityCalls, hashCalls, rejectedDecode;
static NSUInteger orphanIndex, replacementIndex, lateIndex;
static NSKeyedUnarchiver *reader; // Non-owning; the instantiate pool owns the decoder.
static id aliasTarget;           // Non-owning identity witness, never a lifetime root.

@interface NibAwakeIdentityProbe : NSObject <NSCoding>
@property(readonly) NSUInteger tag;
- (instancetype)initWithTag:(NSUInteger)tag;
@end
@implementation NibAwakeIdentityProbe
- (instancetype)initWithTag:(NSUInteger)tag {
    if ((self = [super init])) { _tag = tag; ++live; ++created; }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self initWithTag:[coder decodeIntegerForKey:@"tag"]])) {
        CHECK(_tag < 100);
        ++decoded[_tag];
        CHECK(!reader || reader == coder);
        reader = (NSKeyedUnarchiver *)coder;
        if (_tag == 40) {
            // After this pool drains the non-top-level child has no autorelease
            // keeping it alive. Later remove its only cache reference in awake.
            @autoreleasepool {
                NibAwakeIdentityProbe *child = [coder decodeObjectForKey:@"orphan"];
                CHECK(child.tag == 60);
            }
        }
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInteger:_tag forKey:@"tag"]; }
- (BOOL)isEqual:(id)other {
    ++equalityCalls;
    return [other isKindOfClass:NibAwakeIdentityProbe.class];
}
- (NSUInteger)hash { ++hashCalls; return 7; }
- (void)awakeFromNib {
    CHECK(live == expectedLive && _tag < 100 && traceCount < 32);
    CHECK(++awakes[_tag] == 1);
    trace[traceCount++] = _tag;
    if (_tag == 40) {
        // finishDecoding precedes awake: a previously untouched record must
        // still reject decoding, rather than joining an expanding awake pass.
        @try {
            [reader mineDecodeReference:ref(lateIndex)];
            CHECK(0);
        } @catch (NSException *error) {
            CHECK([error.name isEqual:NSInvalidUnarchiveOperationException]);
            ++rejectedDecode;
        }
        // Mutating the decoder cache must not replace or append objects in the
        // already captured decoded-object snapshot. In particular the orphan
        // must survive this removal and still receive its pending callback.
        [reader mineSubstitute:nil atReference:ref(orphanIndex)];
        CHECK(live == expectedLive);
        NibAwakeIdentityProbe *late = [[[NibAwakeIdentityProbe alloc] initWithTag:70] autorelease];
        ++expectedLive;
        [reader mineSubstitute:late atReference:ref(replacementIndex)];
        [reader mineSubstitute:late atReference:ref(lateIndex)];
    }
    CHECK(live == expectedLive);
}
- (void)dealloc { --live; ++destroyed; [super dealloc]; }
@end

@interface NibAwakeIdentityAlias : NSObject <NSCoding> {
    id _target;
}
@end
@implementation NibAwakeIdentityAlias
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _target = [[coder decodeObjectForKey:@"target"] retain];
        CHECK(_target);
        ++aliasInitializations;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_target forKey:@"target"]; }
- (id)awakeAfterUsingCoder:(NSCoder *)coder {
    (void)coder;
    CHECK(!aliasTarget || aliasTarget == _target);
    aliasTarget = _target;
    ++aliasReplacements;
    return _target;
}
- (void)dealloc { [_target release]; [super dealloc]; }
@end

@interface NibAwakeIdentityConnector : NSNibConnector
- (void)connect;
@end
@implementation NibAwakeIdentityConnector
- (void)connect { ++connections; }
- (void)awakeFromNib { ++connectorAwakes; }
@end
static void graphDidAwake(id object, SEL selector) {
    (void)object; (void)selector; ++graphAwakes;
}

static NSData *checkArchive(BOOL ownerPresent) {
    NSMutableArray *objects = [NSMutableArray arrayWithObject:@"$null"];
    id array = type(objects, @"NSArray"), probe = type(objects, @"NibAwakeIdentityProbe");
    id alias = type(objects, @"NibAwakeIdentityAlias");
    id owner = add(objects, @{ @"$class": probe, @"tag": @90 });
    id a = add(objects, @{ @"$class": probe, @"tag": @10 });
    id b = add(objects, @{ @"$class": probe, @"tag": @20 });
    replacementIndex = [b[@"CF$UID"] unsignedIntegerValue];
    id shared = add(objects, @{ @"$class": probe, @"tag": @30 });
    id aliasA = add(objects, @{ @"$class": alias, @"target": shared });
    id aliasB = add(objects, @{ @"$class": alias, @"target": shared });
    id orphan = add(objects, @{ @"$class": probe, @"tag": @60 });
    orphanIndex = [orphan[@"CF$UID"] unsignedIntegerValue];
    id mutator = add(objects, @{ @"$class": probe, @"tag": @40, @"orphan": orphan });
    id tail = add(objects, @{ @"$class": probe, @"tag": @50 });
    id lazy = add(objects, @{ @"$class": probe, @"tag": @80 });
    lateIndex = [lazy[@"CF$UID"] unsignedIntegerValue];
    // Deliberately not object-table order. Aliases and a direct reference all
    // yield shared, but two distinct equal/hash-colliding probes remain unique.
    id top = add(objects, @{ @"$class": array,
        @"NS.objects": @[mutator, b, aliasB, a, aliasA, shared, tail] });
    id connector = add(objects, @{ @"$class": type(objects, @"NibAwakeIdentityConnector") });
    id links = add(objects, @{ @"$class": array, @"NS.objects": @[connector] });
    id root = add(objects, @{ @"$class": type(objects, @"NSIBObjectData"),
        @"NSRoot": ownerPresent ? owner : ref(0), @"NSTopLevelObjects": top, @"NSConnections": links });
    return plist(objects, root);
}

static void checkCase(BOOL ownerPresent) {
    CHECK(live == 0);
    created = destroyed = traceCount = 0;
    memset(awakes, 0, sizeof awakes);
    memset(decoded, 0, sizeof decoded);
    aliasInitializations = aliasReplacements = connections = connectorAwakes = graphAwakes = 0;
    equalityCalls = hashCalls = rejectedDecode = 0;
    reader = nil; aliasTarget = nil;
    @autoreleasepool {
        NibAwakeIdentityProbe *owner = [[NibAwakeIdentityProbe alloc] initWithTag:90];
        expectedLive = 7; // Owner, five top identities, and the cache-only orphan.
        NSNib *nib = [[[NSNib alloc] initWithNibData:checkArchive(ownerPresent) bundle:nil] autorelease];
        NSArray *top = nil;
        CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count == 7 && aliasInitializations == 2 && aliasReplacements == 2);
        CHECK(top[2] == top[4] && top[4] == top[5] && top[2] == aliasTarget);
        CHECK(top[1] != top[3]);
        // Neither the linear identity baseline nor pointer-personality hashing
        // may send value-equality/hash messages to these instances.
        CHECK(equalityCalls == 0 && hashCalls == 0);
        CHECK([top[1] isEqual:top[3]] && [top[1] hash] == [top[3] hash]);
        CHECK([owner isEqual:top[1]]); // The absent-owner fallback is identity too.
        const NSUInteger present[] = {90, 40, 60, 20, 30, 10, 50};
        const NSUInteger absent[] = {40, 60, 20, 30, 10, 50, 90};
        CHECK(traceCount == 7);
        CHECK(memcmp(trace, ownerPresent ? present : absent, sizeof present) == 0);
        CHECK(awakes[70] == 0 && awakes[80] == 0 && decoded[70] == 0 && decoded[80] == 0);
        CHECK(connections == 1 && connectorAwakes == 0 && graphAwakes == 0 && rejectedDecode == 1);
        CHECK(live == expectedLive && created == 8 && destroyed == 0);
        [owner release];
    }
    reader = nil; aliasTarget = nil;
    CHECK(live == 0 && destroyed == created);
}

// Benchmark callbacks intentionally do nothing. Checksum consumes decoded
// objects outside callbacks; no app classes, swizzling, or GUI initialization.
@interface NibAwakeBenchObject : NSObject <NSCoding>
@property(readonly) NSUInteger tag;
@end
@implementation NibAwakeBenchObject
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) _tag = [coder decodeIntegerForKey:@"tag"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInteger:_tag forKey:@"tag"]; }
- (void)awakeFromNib {}
@end
static NSData *benchArchive(NSUInteger count) {
    NSMutableArray *objects = [NSMutableArray arrayWithObject:@"$null"];
    id array = type(objects, @"NSArray"), probe = type(objects, @"NibAwakeBenchObject");
    NSMutableArray *entries = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 1; i <= count; ++i)
        [entries addObject:add(objects, @{ @"$class": probe, @"tag": @(i) })];
    id top = add(objects, @{ @"$class": array, @"NS.objects": entries });
    id root = add(objects, @{ @"$class": type(objects, @"NSIBObjectData"),
        @"NSRoot": ref(0), @"NSTopLevelObjects": top });
    return plist(objects, root);
}
static int bench(NSUInteger count, NSUInteger rounds) {
    @autoreleasepool {
        NSNib *nib = [[NSNib alloc] initWithNibData:benchArchive(count) bundle:nil];
        uint64_t checksum = 0;
        uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        for (NSUInteger round = 0; round < rounds; ++round) {
            @autoreleasepool {
                NSArray *top = nil;
                CHECK([nib instantiateWithOwner:nil topLevelObjects:&top] && top.count == count);
                checksum += top.count + [(NibAwakeBenchObject *)top.firstObject tag]
                                      + [(NibAwakeBenchObject *)top.lastObject tag];
            }
        }
        uint64_t elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start;
        CHECK(checksum == (uint64_t)rounds * (2 * count + 1));
        printf("nib-awake-bench:objects=%lu rounds=%lu ns=%llu checksum=%llu\n",
               (unsigned long)count, (unsigned long)rounds,
               (unsigned long long)elapsed, (unsigned long long)checksum);
        [nib release];
    }
    return 0;
}
static NSUInteger positive(const char *text) {
    char *end = NULL;
    unsigned long value = strtoul(text, &end, 10);
    return text[0] && end && !*end && value > 0 && value <= 1000000 ? value : 0;
}
int main(int argc, char **argv) {
    @try {
        if (argc == 4 && (!strcmp(argv[1], "bench") || !strcmp(argv[1], "--bench"))) {
            NSUInteger count = positive(argv[2]), rounds = positive(argv[3]);
            if (count && rounds) return bench(count, rounds);
        } else if (argc == 1 || (argc == 2 && (!strcmp(argv[1], "check") || !strcmp(argv[1], "--check")))) {
            @autoreleasepool {
                CHECK(class_addMethod(objc_getClass("MineNibData"), @selector(awakeFromNib),
                                      (IMP)graphDidAwake, "v@:"));
                checkCase(YES);
                checkCase(NO);
            }
            puts("nib-awake-identity:aliases equal-distinct owner-present-absent order snapshot lifetime skips");
            return 0;
        }
        fprintf(stderr, "usage: %s [check | bench OBJECTS ROUNDS]\n", argv[0]);
        return 2;
    } @catch (NSException *error) {
        fprintf(stderr, "nib-awake-identity:%s %s\n", error.name.UTF8String, error.reason.UTF8String);
        return 1;
    }
}
