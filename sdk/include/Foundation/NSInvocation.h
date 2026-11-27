/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSMethodSignature.h>
@interface NSInvocation : NSObject
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)signature;
@property(readonly,retain) NSMethodSignature *methodSignature;
@property(assign) id target;
@property SEL selector;
@property(readonly) BOOL argumentsRetained;
- (void)retainArguments;
- (void)setArgument:(void *)argument atIndex:(NSInteger)index;
- (void)getArgument:(void *)argument atIndex:(NSInteger)index;
- (void)setReturnValue:(void *)value;
- (void)getReturnValue:(void *)value;
- (void)invoke;
- (void)invokeWithTarget:(id)target;
@end
@interface NSObject (NSInvocationForwarding)
- (void)forwardInvocation:(NSInvocation *)invocation;
+ (void)forwardInvocation:(NSInvocation *)invocation;
@end
