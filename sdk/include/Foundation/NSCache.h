/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>

@class NSCache<KeyType, ObjectType>;
@protocol NSCacheDelegate <NSObject>
@optional
- (void)cache:(NSCache *)cache willEvictObject:(id)object;
@end

@protocol NSDiscardableContent <NSObject>
- (BOOL)beginContentAccess;
- (void)endContentAccess;
- (void)discardContentIfPossible;
- (BOOL)isContentDiscarded;
@end

@interface NSCache<KeyType, ObjectType> : NSObject
@property(copy) NSString *name;
@property(weak) id<NSCacheDelegate> delegate;
@property NSUInteger totalCostLimit, countLimit;
@property BOOL evictsObjectsWithDiscardedContent;
- (ObjectType)objectForKey:(KeyType)key;
- (void)setObject:(ObjectType)object forKey:(KeyType)key;
- (void)setObject:(ObjectType)object forKey:(KeyType)key cost:(NSUInteger)cost;
- (void)removeObjectForKey:(KeyType)key;
- (void)removeAllObjects;
@end
