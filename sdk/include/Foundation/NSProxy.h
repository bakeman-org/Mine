/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSMethodSignature.h>
@class NSInvocation;
__attribute__((objc_root_class))
@interface NSProxy<NSObject> {
    Class isa;
}
+ (instancetype)alloc;
+ (instancetype)allocWithZone:(NSZone *)zone;
+ (Class)class;
+ (Class)superclass;
+ (BOOL)respondsToSelector:(SEL)selector;
- (void)dealloc;
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector;
- (id)forwardingTargetForSelector:(SEL)selector;
- (void)forwardInvocation:(NSInvocation *)invocation;
- (void)doesNotRecognizeSelector:(SEL)selector;
@end
