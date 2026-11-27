/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSCoder.h>

typedef NSUInteger NSExpressionType;
enum {
    NSConstantValueExpressionType=0,NSEvaluatedObjectExpressionType=1,
    NSVariableExpressionType=2,NSKeyPathExpressionType=3,NSAggregateExpressionType=14
};
@interface NSExpression : NSObject <NSCopying,NSCoding>
+ (instancetype)expressionForConstantValue:(id)value;
+ (instancetype)expressionForEvaluatedObject;
+ (instancetype)expressionForVariable:(NSString *)name;
+ (instancetype)expressionForKeyPath:(NSString *)path;
+ (instancetype)expressionForAggregate:(NSArray<NSExpression *> *)expressions;
@property(readonly) NSExpressionType expressionType;
@property(readonly, retain) id constantValue,collection;
@property(readonly, copy) NSString *keyPath,*variable;
- (id)expressionValueWithObject:(id)object context:(NSMutableDictionary *)context;
@end
