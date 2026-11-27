/* SPDX-License-Identifier: MIT -- original declaration of KVC object specifiers. */
#pragma once
#import <Foundation/NSArray.h>
@class NSString,NSScriptClassDescription;
enum {
    NSNoSpecifierError=0,
    NSNoTopLevelContainersSpecifierError=1,
    NSContainerSpecifierError=2,
    NSUnknownKeySpecifierError=3,
    NSInvalidIndexSpecifierError=4,
    NSInternalSpecifierError=5,
    NSOperationNotSupportedForKeySpecifierError=6,
};
@interface NSScriptObjectSpecifier : NSObject
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key;
- (instancetype)initWithContainerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key;
@property(nonatomic,retain) NSScriptClassDescription *containerClassDescription;
@property(nonatomic,retain) NSScriptObjectSpecifier *containerSpecifier;
@property(nonatomic,assign) NSScriptObjectSpecifier *childSpecifier;
@property(nonatomic,copy) NSString *key;
@property(nonatomic) BOOL containerIsObjectBeingTested,containerIsRangeContainerObject;
@property(nonatomic) NSInteger evaluationErrorNumber;
@property(readonly) NSScriptObjectSpecifier *evaluationErrorSpecifier;
- (id)objectsByEvaluatingSpecifier;
- (id)objectsByEvaluatingWithContainers:(id)containers;
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count;
@end
@interface NSPropertySpecifier : NSScriptObjectSpecifier
@end
@interface NSIndexSpecifier : NSScriptObjectSpecifier
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key index:(NSInteger)index;
@property(nonatomic) NSInteger index;
@end
@interface NSNameSpecifier : NSScriptObjectSpecifier
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key name:(NSString *)name;
@property(nonatomic,copy) NSString *name;
@end
@interface NSUniqueIDSpecifier : NSScriptObjectSpecifier
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key uniqueID:(id)identifier;
@property(nonatomic,retain) id uniqueID;
@end

@interface NSObject (NSComparisonMethods)
- (BOOL)isEqualTo:(id)object;
- (BOOL)isNotEqualTo:(id)object;
- (BOOL)isGreaterThan:(id)object;
- (BOOL)isGreaterThanOrEqualTo:(id)object;
- (BOOL)isLessThan:(id)object;
- (BOOL)isLessThanOrEqualTo:(id)object;
- (BOOL)doesContain:(id)object;
- (BOOL)isLike:(NSString *)pattern;
- (BOOL)isCaseInsensitiveLike:(NSString *)pattern;
@end
