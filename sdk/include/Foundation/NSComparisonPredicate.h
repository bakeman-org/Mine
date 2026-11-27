/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSPredicate.h>
#import <Foundation/NSExpression.h>

typedef NSUInteger NSComparisonPredicateModifier;
enum { NSDirectPredicateModifier=0,NSAllPredicateModifier=1,NSAnyPredicateModifier=2 };
typedef NSUInteger NSPredicateOperatorType;
enum {
    NSLessThanPredicateOperatorType=0,NSLessThanOrEqualToPredicateOperatorType=1,
    NSGreaterThanPredicateOperatorType=2,NSGreaterThanOrEqualToPredicateOperatorType=3,
    NSEqualToPredicateOperatorType=4,NSNotEqualToPredicateOperatorType=5,
    NSMatchesPredicateOperatorType=6,NSLikePredicateOperatorType=7,
    NSBeginsWithPredicateOperatorType=8,NSEndsWithPredicateOperatorType=9,
    NSInPredicateOperatorType=10,NSCustomSelectorPredicateOperatorType=11,
    NSContainsPredicateOperatorType=99,NSBetweenPredicateOperatorType=100
};
typedef NSUInteger NSComparisonPredicateOptions;
enum { NSCaseInsensitivePredicateOption=1,NSDiacriticInsensitivePredicateOption=2,
       NSNormalizedPredicateOption=4,NSLocaleSensitivePredicateOption=8 };
@interface NSComparisonPredicate : NSPredicate
+ (NSPredicate *)predicateWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                                     modifier:(NSComparisonPredicateModifier)modifier
                                         type:(NSPredicateOperatorType)type options:(NSComparisonPredicateOptions)options;
+ (NSPredicate *)predicateWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                               customSelector:(SEL)selector;
- (instancetype)initWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                               modifier:(NSComparisonPredicateModifier)modifier
                                   type:(NSPredicateOperatorType)type options:(NSComparisonPredicateOptions)options;
- (instancetype)initWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                         customSelector:(SEL)selector;
@property(readonly, retain) NSExpression *leftExpression,*rightExpression;
@property(readonly) NSComparisonPredicateModifier comparisonPredicateModifier;
@property(readonly) NSPredicateOperatorType predicateOperatorType;
@property(readonly) NSComparisonPredicateOptions options;
@property(readonly) SEL customSelector;
@end
