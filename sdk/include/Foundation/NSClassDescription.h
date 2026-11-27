/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSNotification.h>

FOUNDATION_EXPORT NSNotificationName NSClassDescriptionNeededForClassNotification;
@interface NSClassDescription : NSObject
+ (void)registerClassDescription:(NSClassDescription *)description forClass:(Class)describedClass;
+ (void)invalidateClassDescriptionCache;
+ (NSClassDescription *)classDescriptionForClass:(Class)describedClass;
@property(readonly, copy) NSArray<NSString *> *attributeKeys, *toOneRelationshipKeys, *toManyRelationshipKeys;
- (NSString *)inverseForRelationshipKey:(NSString *)key;
@end

@interface NSObject (NSClassDescriptionPrimitives)
@property(readonly, copy) NSClassDescription *classDescription;
@property(readonly, copy) NSArray<NSString *> *attributeKeys, *toOneRelationshipKeys, *toManyRelationshipKeys;
- (NSString *)inverseForRelationshipKey:(NSString *)key;
@end
