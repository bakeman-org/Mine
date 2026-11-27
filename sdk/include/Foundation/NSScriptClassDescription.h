/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSClassDescription.h>
#import <Foundation/NSScriptCommand.h>

@interface NSScriptClassDescription : NSClassDescription
+ (NSScriptClassDescription *)classDescriptionForClass:(Class)describedClass;
- (instancetype)initWithSuiteName:(NSString *)suiteName className:(NSString *)className dictionary:(NSDictionary *)declaration;
@property(readonly, copy) NSString *suiteName, *className, *implementationClassName, *defaultSubcontainerAttributeKey;
@property(readonly, retain) NSScriptClassDescription *superclassDescription;
@property(readonly) uint32_t appleEventCode;
- (BOOL)matchesAppleEventCode:(uint32_t)code;
- (BOOL)supportsCommand:(NSScriptCommandDescription *)command;
- (SEL)selectorForCommand:(NSScriptCommandDescription *)command;
- (NSString *)typeForKey:(NSString *)key;
- (NSScriptClassDescription *)classDescriptionForKey:(NSString *)key;
- (uint32_t)appleEventCodeForKey:(NSString *)key;
- (NSString *)keyWithAppleEventCode:(uint32_t)code;
- (BOOL)isLocationRequiredToCreateForKey:(NSString *)key;
- (BOOL)hasPropertyForKey:(NSString *)key;
- (BOOL)hasOrderedToManyRelationshipForKey:(NSString *)key;
- (BOOL)hasReadablePropertyForKey:(NSString *)key;
- (BOOL)hasWritablePropertyForKey:(NSString *)key;
- (BOOL)isReadOnlyKey:(NSString *)key;
@end

@interface NSObject (NSScriptClassDescription)
@property(readonly) uint32_t classCode;
@end
