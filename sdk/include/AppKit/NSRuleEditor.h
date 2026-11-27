/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <Foundation/NSIndexSet.h>

@class NSRuleEditor, NSPredicate;
typedef NSUInteger NSRuleEditorNestingMode;
enum { NSRuleEditorNestingModeSingle,NSRuleEditorNestingModeList,NSRuleEditorNestingModeCompound,
       NSRuleEditorNestingModeSimple };
typedef NSUInteger NSRuleEditorRowType;
enum { NSRuleEditorRowTypeSimple,NSRuleEditorRowTypeCompound };
typedef NSString *NSRuleEditorPredicatePartKey;
FOUNDATION_EXPORT NSNotificationName const NSRuleEditorRowsDidChangeNotification;
FOUNDATION_EXPORT NSRuleEditorPredicatePartKey const NSRuleEditorPredicateLeftExpression,NSRuleEditorPredicateRightExpression,
    NSRuleEditorPredicateComparisonModifier,NSRuleEditorPredicateOptions,NSRuleEditorPredicateOperatorType,
    NSRuleEditorPredicateCustomSelector,NSRuleEditorPredicateCompoundType;

@protocol NSRuleEditorDelegate <NSObject>
- (NSInteger)ruleEditor:(NSRuleEditor *)editor numberOfChildrenForCriterion:(id)criterion withRowType:(NSRuleEditorRowType)type;
- (id)ruleEditor:(NSRuleEditor *)editor child:(NSInteger)index forCriterion:(id)criterion withRowType:(NSRuleEditorRowType)type;
- (id)ruleEditor:(NSRuleEditor *)editor displayValueForCriterion:(id)criterion inRow:(NSInteger)row;
@optional
- (NSDictionary<NSRuleEditorPredicatePartKey,id> *)ruleEditor:(NSRuleEditor *)editor
              predicatePartsForCriterion:(id)criterion withDisplayValue:(id)value inRow:(NSInteger)row;
- (void)ruleEditorRowsDidChange:(NSNotification *)notification;
@end

@interface NSRuleEditor : NSControl
@property(nonatomic,assign) id<NSRuleEditorDelegate> delegate;
@property(nonatomic,getter=isEditable) BOOL editable;
@property(nonatomic) NSRuleEditorNestingMode nestingMode;
@property(nonatomic) BOOL canRemoveAllRows;
@property(nonatomic) CGFloat rowHeight;
@property(nonatomic,copy) NSDictionary<NSString *,NSString *> *formattingDictionary;
@property(nonatomic,copy) NSString *formattingStringsFilename;
@property(readonly) NSInteger numberOfRows;
@property(readonly,copy) NSIndexSet *selectedRowIndexes;
@property(readonly,retain) NSPredicate *predicate;
- (void)reloadCriteria;
- (void)setCriteria:(NSArray *)criteria andDisplayValues:(NSArray *)values forRowAtIndex:(NSInteger)row;
- (NSArray *)criteriaForRow:(NSInteger)row;
- (NSArray *)displayValuesForRow:(NSInteger)row;
- (NSInteger)parentRowForRow:(NSInteger)row;
- (NSIndexSet *)subrowIndexesForRow:(NSInteger)row;
- (NSInteger)rowForDisplayValue:(id)value;
- (NSRuleEditorRowType)rowTypeForRow:(NSInteger)row;
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)addRow:(id)sender;
- (void)insertRowAtIndex:(NSInteger)row withRowType:(NSRuleEditorRowType)type
                asSubrowOfRow:(NSInteger)parent animate:(BOOL)animate;
- (void)removeRowAtIndex:(NSInteger)row;
- (void)removeRowsAtIndexes:(NSIndexSet *)indexes includeSubrows:(BOOL)include;
- (void)reloadPredicate;
- (NSPredicate *)predicateForRow:(NSInteger)row;
@end
