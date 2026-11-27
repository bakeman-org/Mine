/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSData.h>
#import <Foundation/NSNotification.h>
FOUNDATION_EXPORT NSNotificationName const NSUbiquitousKeyValueStoreDidChangeExternallyNotification;
FOUNDATION_EXPORT NSString *const NSUbiquitousKeyValueStoreChangeReasonKey,
    *const NSUbiquitousKeyValueStoreChangedKeysKey;
enum { NSUbiquitousKeyValueStoreServerChange=0, NSUbiquitousKeyValueStoreInitialSyncChange=1,
       NSUbiquitousKeyValueStoreQuotaViolationChange=2, NSUbiquitousKeyValueStoreAccountChange=3 };
@interface NSUbiquitousKeyValueStore : NSObject
+ (NSUbiquitousKeyValueStore *)defaultStore;
- (id)objectForKey:(NSString *)key;
- (void)setObject:(id)object forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (NSArray *)arrayForKey:(NSString *)key;
- (NSDictionary *)dictionaryForKey:(NSString *)key;
- (NSData *)dataForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (long long)longLongForKey:(NSString *)key;
- (double)doubleForKey:(NSString *)key;
- (void)setString:(NSString *)value forKey:(NSString *)key;
- (void)setArray:(NSArray *)value forKey:(NSString *)key;
- (void)setDictionary:(NSDictionary *)value forKey:(NSString *)key;
- (void)setData:(NSData *)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setLongLong:(long long)value forKey:(NSString *)key;
- (void)setDouble:(double)value forKey:(NSString *)key;
- (BOOL)synchronize;
@property(readonly,copy) NSDictionary *dictionaryRepresentation;
@end
