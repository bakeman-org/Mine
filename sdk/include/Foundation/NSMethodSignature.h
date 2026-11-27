/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
@interface NSMethodSignature : NSObject
+ (NSMethodSignature *)signatureWithObjCTypes:(const char *)types;
@property(readonly) NSUInteger numberOfArguments, methodReturnLength, frameLength;
@property(readonly) const char *methodReturnType;
- (const char *)getArgumentTypeAtIndex:(NSUInteger)index;
- (BOOL)isOneway;
@end
