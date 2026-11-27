/* SPDX-License-Identifier: MIT -- durable local cache of the ubiquitous store. */
#import <Foundation/NSUbiquitousKeyValueStore.h>
#import <Foundation/NSBundle.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSUserDefaults.h>
#import <Foundation/NSNumber.h>
#include <dispatch/dispatch.h>

NSNotificationName const NSUbiquitousKeyValueStoreDidChangeExternallyNotification = @"NSUbiquitousKeyValueStoreDidChangeExternallyNotification";
NSString *const NSUbiquitousKeyValueStoreChangeReasonKey = @"NSUbiquitousKeyValueStoreChangeReasonKey";
NSString *const NSUbiquitousKeyValueStoreChangedKeysKey = @"NSUbiquitousKeyValueStoreChangedKeysKey";

@implementation NSUbiquitousKeyValueStore {
    NSUserDefaults *_cache;
    NSString *_domain;
}
+ (NSUbiquitousKeyValueStore *)defaultStore {
    static NSUbiquitousKeyValueStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [self new]; });
    return store;
}
- (instancetype)init {
    if ((self = [super init])) {
        NSString *application = NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName;
        _domain = [[application stringByAppendingString:@".NSUbiquitousKeyValueStore"] copy];
        _cache = [[NSUserDefaults alloc] initWithSuiteName:_domain];
    }
    return self;
}
- (NSDictionary *)dictionaryRepresentation {
    return [_cache persistentDomainForName:_domain] ?: @{};
}
- (id)objectForKey:(NSString *)key { return [self.dictionaryRepresentation objectForKey:key]; }
- (void)setObject:(id)object forKey:(NSString *)key { [_cache setObject:object forKey:key]; }
- (void)removeObjectForKey:(NSString *)key { [_cache removeObjectForKey:key]; }
- (NSString *)stringForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSString.class] ? value : nil;
}
- (NSArray *)arrayForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSArray.class] ? value : nil;
}
- (NSDictionary *)dictionaryForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
- (NSData *)dataForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSData.class] ? value : nil;
}
- (BOOL)boolForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSNumber.class] && [value boolValue];
}
- (long long)longLongForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSNumber.class] ? [value longLongValue] : 0;
}
- (double)doubleForKey:(NSString *)key {
    id value=[self objectForKey:key];return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0;
}
- (void)setString:(NSString *)value forKey:(NSString *)key { [self setObject:value forKey:key]; }
- (void)setArray:(NSArray *)value forKey:(NSString *)key { [self setObject:value forKey:key]; }
- (void)setDictionary:(NSDictionary *)value forKey:(NSString *)key { [self setObject:value forKey:key]; }
- (void)setData:(NSData *)value forKey:(NSString *)key { [self setObject:value forKey:key]; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (void)setLongLong:(long long)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (void)setDouble:(double)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (BOOL)synchronize {
    [_cache synchronize];
    // Report unavailable iCloud synchronization after flushing the local cache.
    return NO;
}
- (void)dealloc { [_cache release];[_domain release];[super dealloc]; }
@end
