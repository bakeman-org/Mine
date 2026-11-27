/* SPDX-License-Identifier: MIT -- shared typed accessor and observation hooks. */
#pragma once
#import <Foundation/NSKeyValueObserving.h>
#import <Foundation/NSInvocation.h>
#import <objc/runtime.h>
@interface NSInvocation (MineImplementationInvocation)
- (void)mineInvokeImplementation:(IMP)implementation;
@end
#ifdef __cplusplus
extern "C" {
#endif
SEL mineKeySelector(NSString *prefix, NSString *key, NSString *suffix);
NSArray *mineKeyPath(NSString *path);
IMP mineSetterWrapper(Method setter);
NSString *mineObservedSetterKey(id object, SEL selector, Class *original);
void mineInvokeObservedSetter(NSInvocation *invocation, Class original, NSString *key);
void mineAbortChange(id object, NSString *key);
#ifdef __cplusplus
}
#endif
