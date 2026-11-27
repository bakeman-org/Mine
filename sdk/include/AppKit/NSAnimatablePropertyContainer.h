/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
typedef NSString *NSAnimatablePropertyKey;
@protocol NSAnimatablePropertyContainer <NSObject>
@property(copy) NSDictionary<NSAnimatablePropertyKey,id> *animations;
- (instancetype)animator;
- (id)animationForKey:(NSAnimatablePropertyKey)key;
+ (id)defaultAnimationForKey:(NSAnimatablePropertyKey)key;
@end
