/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSRuleEditor.h>
#import <Foundation/NSComparisonPredicate.h>
#import <CoreData/CoreData.h>

@interface NSPredicateEditorRowTemplate : NSObject <NSCopying,NSCoding>
- (instancetype)initWithLeftExpressions:(NSArray<NSExpression *> *)left
                        rightExpressions:(NSArray<NSExpression *> *)right
                                  modifier:(NSComparisonPredicateModifier)modifier
                                 operators:(NSArray<NSNumber *> *)operators options:(NSUInteger)options;
- (instancetype)initWithLeftExpressions:(NSArray<NSExpression *> *)left
             rightExpressionAttributeType:(NSAttributeType)type
                                  modifier:(NSComparisonPredicateModifier)modifier
                                 operators:(NSArray<NSNumber *> *)operators options:(NSUInteger)options;
- (instancetype)initWithCompoundTypes:(NSArray<NSNumber *> *)types;
@property(readonly,copy) NSArray<NSExpression *> *leftExpressions,*rightExpressions;
@property(readonly,copy) NSArray<NSNumber *> *compoundTypes,*operators;
@property(readonly) NSComparisonPredicateModifier modifier;
@property(readonly) NSUInteger options;
@property(readonly) NSAttributeType rightExpressionAttributeType;
@property(readonly,copy) NSArray<NSView *> *templateViews;
+ (NSArray<NSPredicateEditorRowTemplate *> *)templatesWithAttributeKeyPaths:(NSArray<NSString *> *)paths
                                                               inEntityDescription:(NSEntityDescription *)entity;
- (double)matchForPredicate:(NSPredicate *)predicate;
- (void)setPredicate:(NSPredicate *)predicate;
- (NSArray<NSPredicate *> *)displayableSubpredicatesOfPredicate:(NSPredicate *)predicate;
- (NSPredicate *)predicateWithSubpredicates:(NSArray<NSPredicate *> *)subpredicates;
@end

@interface NSPredicateEditor : NSRuleEditor
@property(nonatomic,copy) NSArray<NSPredicateEditorRowTemplate *> *rowTemplates;
@end
