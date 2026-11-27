/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>

@class NSString;
@interface NSHost : NSObject
+ (instancetype)currentHost;
+ (instancetype _Nullable)hostWithName:(NSString * _Nullable)name;
+ (instancetype _Nullable)hostWithAddress:(NSString * _Nonnull)address;
+ (BOOL)isHostCacheEnabled;
+ (void)setHostCacheEnabled:(BOOL)enabled;
+ (void)flushHostCache;
@property(readonly, copy) NSArray<NSString *> *names;
@property(readonly, copy) NSArray<NSString *> *addresses;
@property(readonly, copy, nullable) NSString *name;
@property(readonly, copy, nullable) NSString *address;
@property(readonly, copy, nullable) NSString *localizedName;
- (BOOL)isEqualToHost:(NSHost *)other;
@end
