/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>

static unsigned checks, failures, destroyed;
static void check(BOOL value, const char *name) {
    ++checks;
    if (!value) { ++failures; fprintf(stderr, "FAIL: %s\n", name); }
}
@interface PointerArrayObject : NSObject <NSCopying>
@end
@implementation PointerArrayObject
- (id)copyWithZone:(NSZone *)zone { return [[PointerArrayObject alloc] init]; }
- (void)dealloc { ++destroyed; [super dealloc]; }
@end

int main(void) {
    NSAutoreleasePool *outer = [NSAutoreleasePool new];
    NSPointerArray *strong = [[NSPointerArray alloc] init];
    NSAutoreleasePool *inner = [NSAutoreleasePool new];
    PointerArrayObject *a = [PointerArrayObject new], *b = [PointerArrayObject new];
    [strong addPointer:a]; [strong addPointer:NULL]; [strong addPointer:b];
    [a release]; [b release];
    check(strong.count == 3 && destroyed == 0, "strong ownership and nil count");
    check([strong pointerAtIndex:0] == a && [strong pointerAtIndex:1] == NULL &&
          [strong pointerAtIndex:2] == b, "ordered pointers and nil hole");
    NSUInteger visits = 0, nulls = 0;
    for (id object in strong) { ++visits; if (!object) ++nulls; }
    check(visits == 3 && nulls == 1, "fast enumeration includes nil");
    check(strong.allObjects.count == 2, "object snapshot omits nil");
    NSPointerArray *copy = [strong copy];
    [strong compact];
    check(strong.count == 2 && [strong pointerAtIndex:1] == b && copy.count == 3,
          "compaction and independent copy");
    strong.count = 0;
    check(destroyed == 0, "copied strong array owns objects");
    [copy release];
    [inner drain];
    check(destroyed == 2, "last ownership released after snapshot and copy");
    [strong release];

    NSPointerArray *weak = [[NSPointerArray alloc] initWithOptions:NSPointerFunctionsWeakMemory];
    id owners[80];
    for (NSUInteger i = 0; i < 80; ++i) {
        owners[i] = [PointerArrayObject new];
        [weak addPointer:owners[i]];
    }
    [weak insertPointer:NULL atIndex:0];
    [weak insertPointer:owners[79] atIndex:40];
    [weak removePointerAtIndex:0];
    check(weak.count == 81, "weak slots survive repeated growth and insertion");
    inner = [NSAutoreleasePool new];
    check([weak pointerAtIndex:0] == owners[0] && [weak pointerAtIndex:39] == owners[79] &&
          [weak pointerAtIndex:80] == owners[79], "weak order after moving cell pointers");
    NSPointerArray *weakCopy = [weak copy];
    [inner drain];
    for (NSUInteger i = 0; i < 40; ++i) [owners[i] release];
    check(destroyed == 42 && weak.count == 81, "weak slots zero without changing count");
    inner = [NSAutoreleasePool new];
    check([weak pointerAtIndex:0] == NULL && [weakCopy pointerAtIndex:0] == NULL,
          "source and copied weak registrations both zero");
    [weak compact];
    check(weak.count == 41 && weakCopy.count == 81 && [weak pointerAtIndex:0] == owners[79],
          "compaction keeps only live weak pointers in order");
    [weak replacePointerAtIndex:0 withPointer:NULL];
    [weak removePointerAtIndex:1];
    check(weak.count == 40 && [weak pointerAtIndex:0] == NULL, "weak replace and remove");
    weak.count = 100;
    check([weak pointerAtIndex:99] == NULL, "growing count creates nil holes");
    [inner drain];
    for (NSUInteger i = 40; i < 80; ++i) [owners[i] release];
    check(destroyed == 82, "weak storage never retains delegate objects");
    [weak compact]; [weakCopy compact];
    check(weak.count == 0 && weakCopy.count == 0, "all dead registrations compact away");
    [weak release]; [weakCopy release];

    NSPointerArray *copiedObjects = [[NSPointerArray alloc] initWithOptions:NSPointerFunctionsCopyIn];
    id original = [PointerArrayObject new];
    [copiedObjects addPointer:original];
    inner = [NSAutoreleasePool new];
    check([copiedObjects pointerAtIndex:0] != original, "copy-in acquires a separate object");
    [inner drain]; [original release]; [copiedObjects release];
    check(destroyed == 84, "copy-in balances both object lifetimes");

    NSPointerArray *bounds = [NSPointerArray strongObjectsPointerArray];
    BOOL caught = NO;
    @try { [bounds pointerAtIndex:0]; }
    @catch (NSException *error) { caught = [error.name isEqual:NSRangeException]; }
    check(caught, "out of range access raises NSRangeException");
    caught = NO;
    @try { [bounds insertPointer:NULL atIndex:1]; }
    @catch (NSException *error) { caught = [error.name isEqual:NSRangeException]; }
    check(caught, "out of range insertion raises NSRangeException");
    [bounds addPointer:NULL];
    NSFastEnumerationState state = {0}; id buffer[2];
    [bounds countByEnumeratingWithState:&state objects:buffer count:2];
    unsigned long generation = *state.mutationsPtr;
    [bounds replacePointerAtIndex:0 withPointer:NULL];
    check(*state.mutationsPtr != generation, "replacement invalidates enumeration generation");
    printf("pointer_array: %u checks, %u failures\n", checks, failures);
    [outer drain];
    return failures ? 1 : 0;
}
