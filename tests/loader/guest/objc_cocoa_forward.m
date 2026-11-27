/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#define TEST(x)                                                                                    \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "forward line %d\n", __LINE__);                                        \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
@protocol Routed
- (double)mix:(NSInteger)a
            b:(NSInteger)b
            c:(NSInteger)c
            d:(NSInteger)d
            e:(NSInteger)e
            f:(double)f
            g:(double)g
            h:(double)h
            i:(double)i
            j:(double)j
            k:(double)k
            l:(double)l
            m:(double)m
            n:(double)n;
- (NSRect)box:(NSPoint)p size:(NSSize)s offset:(NSInteger)q;
- (double)sum:(int)count, ...;
- (NSRect)absent;
- (NSUInteger)mapped:(NSString *)value;
- (NSUInteger)computed:(NSUInteger)value;
- (NSString *)echo:(NSString *)value;
- (void)fill:(NSUInteger *)value number:(NSUInteger)number;
- (void)fail;
@end
@interface Destination : NSObject
+ (NSInteger)classAnswer;
@end
@implementation Destination
- (NSUInteger)countValue:(NSString *)value { return value.length; }
- (NSString *)echo:(NSString *)value { return [value stringByAppendingString:@"!"]; }
- (void)fill:(NSUInteger *)value number:(NSUInteger)number { *value=number+5; }
- (void)fail { @throw [NSException exceptionWithName:NSGenericException reason:@"slow forwarding" userInfo:nil]; }
+ (NSInteger)classAnswer {
    return 219;
}
- (double)mix:(NSInteger)a
            b:(NSInteger)b
            c:(NSInteger)c
            d:(NSInteger)d
            e:(NSInteger)e
            f:(double)f
            g:(double)g
            h:(double)h
            i:(double)i
            j:(double)j
            k:(double)k
            l:(double)l
            m:(double)m
            n:(double)n {
    return a + 2 * b + 3 * c + 4 * d + 5 * e + f + 2 * g + 3 * h + 4 * i + 5 * j + 6 * k + 7 * l +
           8 * m + 9 * n;
}
- (NSRect)box:(NSPoint)p size:(NSSize)s offset:(NSInteger)q {
    return NSMakeRect(p.x + q, p.y - q, s.width, s.height);
}
- (double)sum:(int)count, ... {
    double total = 0;
    va_list args;
    va_start(args, count);
    for (int i = 0; i < count; i++)
        total += va_arg(args, double);
    va_end(args);
    return total;
}
@end
@interface SlowRouter : NSProxy {
    id _destination;
}
- (instancetype)initWithDestination:(id)destination;
@end
@implementation SlowRouter
- (instancetype)initWithDestination:(id)destination { _destination=destination;return self; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    if(selector==@selector(mapped:))selector=@selector(countValue:);
    if(selector==@selector(computed:))return [NSMethodSignature signatureWithObjCTypes:"Q@:Q"];
    return [_destination methodSignatureForSelector:selector];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    if(invocation.target!=self)abort();
    if(invocation.selector==@selector(computed:)) {
        NSUInteger value;[invocation getArgument:&value atIndex:2];value+=1000;[invocation setReturnValue:&value];return;
    }
    if(invocation.selector==@selector(mapped:))invocation.selector=@selector(countValue:);
    [invocation invokeWithTarget:_destination];
}
@end
@interface SlowClassRouter : NSObject
+ (NSInteger)classAnswer;
@end
@implementation SlowClassRouter
+ (NSMethodSignature *)methodSignatureForSelector:(SEL)selector { return [Destination methodSignatureForSelector:selector]; }
+ (void)forwardInvocation:(NSInvocation *)invocation { [invocation invokeWithTarget:Destination.class]; }
@end
@interface Router : NSObject
@property(nonatomic, strong) id destination;
@end
@implementation Router
- (id)forwardingTargetForSelector:(SEL)s {
    return s == @selector(absent) ? self : self.destination;
}
+ (id)forwardingTargetForSelector:(SEL)s {
    return [Destination class];
}
@end
@interface Router (ClassCall)
+ (NSInteger)classAnswer;
@end
int main(void) {
    @autoreleasepool {
        Router *router = [Router new];
        Destination *target = [Destination new];
        router.destination = target;
        id<Routed> proxy = (id)router;
        double total = [proxy mix:1 b:2 c:3 d:4 e:5 f:.5 g:1 h:1.5 i:2 j:2.5 k:3 l:3.5 m:4 n:4.5];
        TEST(total == 197.5 && [Router classAnswer] == 219);
        NSRect r = [proxy box:NSMakePoint(1.5, 8) size:NSMakeSize(42, 3) offset:6];
        TEST(NSEqualRects(r, NSMakeRect(7.5, 2, 42, 3)));
        TEST(([proxy sum:3, 1.5, 2.25, 4.5] == 8.25));
        NSMethodSignature *sig = [target methodSignatureForSelector:@selector(box:size:offset:)];
        TEST(sig.numberOfArguments == 5 && sig.methodReturnLength == sizeof(NSRect) &&
             !strcmp(sig.methodReturnType, @encode(NSRect)));
        TEST(!strcmp([sig getArgumentTypeAtIndex:2], @encode(NSPoint)) && sig.frameLength == 56 &&
             !sig.isOneway);
        TEST([Destination instanceMethodSignatureForSelector:@selector(sum:)].numberOfArguments ==
             3);
        TEST([router methodSignatureForSelector:@selector(absent)] == nil);
        char encoding[] = "Vv20@0:8i16";
        NSMethodSignature *stored = [NSMethodSignature signatureWithObjCTypes:encoding];
        encoding[0] = 'x';
        TEST(stored.isOneway && stored.methodReturnLength == 0 && stored.frameLength == 20);
        BOOL caught = NO;
        @try {
            (void)[proxy absent];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSInvalidArgumentException] &&
                     strstr(e.reason.UTF8String, "absent");
        }
        TEST(caught);
        id<Routed> slow=(id)[[SlowRouter alloc] initWithDestination:target];
        TEST([slow mix:1 b:2 c:3 d:4 e:5 f:.5 g:1 h:1.5 i:2 j:2.5 k:3 l:3.5 m:4 n:4.5]==197.5);
        TEST([slow mapped:@"mapped value"]==12 && [slow computed:19]==1019);
        TEST([[slow echo:@"value"] isEqual:@"value!"] && [SlowClassRouter classAnswer]==219);
        NSUInteger written=0;[slow fill:&written number:37];TEST(written==42);
        caught=NO;@try{[slow fail];}@catch(NSException *e){caught=[e.name isEqual:NSGenericException] && [e.reason isEqual:@"slow forwarding"];}
        TEST(caught);
        NSRect aggregate=[slow box:NSMakePoint(1.5,8) size:NSMakeSize(42,3) offset:6];
        TEST(NSEqualRects(aggregate,[target box:NSMakePoint(1.5,8) size:NSMakeSize(42,3) offset:6]));
        caught = NO;
        @try {
            (void)[sig getArgumentTypeAtIndex:99];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSInvalidArgumentException];
        }
        TEST(caught);
    }
    puts("objc-cocoa-forward:class instance registers stack varargs stret signatures exception");
    return 0;
}
