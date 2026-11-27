/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSString.h>
typedef NSUInteger NSCompoundPredicateType;
enum { NSNotPredicateType = 0, NSAndPredicateType = 1, NSOrPredicateType = 2 };
@interface NSPredicate : NSObject <NSCopying>
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)arguments;
+ (instancetype)predicateWithValue:(BOOL)value;
+ (NSPredicate *)predicateWithFormat:(NSString *)format, ...;
+ (NSPredicate *)predicateWithFormat:(NSString *)format argumentArray:(NSArray *)arguments;
+ (NSPredicate *)predicateWithFormat:(NSString *)format arguments:(va_list)arguments;
#if __has_feature(blocks)
+ (NSPredicate *)predicateWithBlock:(BOOL (^)(id object,
                                              NSDictionary<NSString *, id> *bindings))block;
#endif
- (BOOL)evaluateWithObject:(id)object;
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables;
- (NSPredicate *)predicateWithSubstitutionVariables:(NSDictionary *)variables;
@property(readonly, copy) NSString *predicateFormat;
@end
@interface NSCompoundPredicate : NSPredicate
- (instancetype)initWithType:(NSCompoundPredicateType)type
               subpredicates:(NSArray<NSPredicate *> *)subpredicates;
+ (instancetype)andPredicateWithSubpredicates:(NSArray<NSPredicate *> *)subpredicates;
+ (instancetype)orPredicateWithSubpredicates:(NSArray<NSPredicate *> *)subpredicates;
+ (instancetype)notPredicateWithSubpredicate:(NSPredicate *)predicate;
@property(readonly) NSCompoundPredicateType compoundPredicateType;
@property(readonly, copy) NSArray<NSPredicate *> *subpredicates;
@end
@interface NSArray (NSPredicateFiltering)
- (NSArray *)filteredArrayUsingPredicate:(NSPredicate *)predicate;
@end
@interface NSMutableArray (NSPredicateFiltering)
- (void)filterUsingPredicate:(NSPredicate *)predicate;
@end
@interface NSSet (NSPredicateFiltering)
- (NSSet *)filteredSetUsingPredicate:(NSPredicate *)predicate;
@end
@interface NSMutableSet (NSPredicateFiltering)
- (void)filterUsingPredicate:(NSPredicate *)predicate;
@end
