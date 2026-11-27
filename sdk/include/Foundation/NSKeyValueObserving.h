/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSIndexSet.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSSet.h>

typedef enum __attribute__((flag_enum, enum_extensibility(open))) NSKeyValueObservingOptions : NSUInteger {
    NSKeyValueObservingOptionNew = 1,
    NSKeyValueObservingOptionOld = 2,
    NSKeyValueObservingOptionInitial = 4,
    NSKeyValueObservingOptionPrior = 8
} NSKeyValueObservingOptions;
typedef enum __attribute__((enum_extensibility(open))) NSKeyValueChange : NSUInteger {
    NSKeyValueChangeSetting = 1,
    NSKeyValueChangeInsertion = 2,
    NSKeyValueChangeRemoval = 3,
    NSKeyValueChangeReplacement = 4
} NSKeyValueChange;
typedef enum __attribute__((enum_extensibility(open))) NSKeyValueSetMutationKind : NSUInteger {
    NSKeyValueUnionSetMutation = 1,
    NSKeyValueMinusSetMutation = 2,
    NSKeyValueIntersectSetMutation = 3,
    NSKeyValueSetSetMutation = 4
} NSKeyValueSetMutationKind;
FOUNDATION_EXPORT NSString *const NSKeyValueChangeKindKey,
    *const NSKeyValueChangeNewKey, *const NSKeyValueChangeOldKey,
                                       *const NSKeyValueChangeIndexesKey,
                                           *const NSKeyValueChangeNotificationIsPriorKey;
@interface NSObject (NSKeyValueObserving)
- (void)addObserver:(NSObject *)observer
         forKeyPath:(NSString *)path
            options:(NSKeyValueObservingOptions)options
            context:(void *)context;
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path;
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path context:(void *)context;
- (void)observeValueForKeyPath:(NSString * _Nullable)path
                      ofObject:(id _Nullable)object
                        change:(NSDictionary * _Nullable)change
                       context:(void * _Nullable)context;
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key;
+ (NSSet<NSString *> *)keyPathsForValuesAffectingValueForKey:(NSString *)key;
+ (void)setKeys:(NSArray<NSString *> *)keys triggerChangeNotificationsForDependentKey:(NSString *)dependentKey;
- (void)willChangeValueForKey:(NSString *)key;
- (void)didChangeValueForKey:(NSString *)key;
- (void)willChange:(NSKeyValueChange)kind
    valuesAtIndexes:(NSIndexSet *)indexes
             forKey:(NSString *)key;
- (void)didChange:(NSKeyValueChange)kind
    valuesAtIndexes:(NSIndexSet *)indexes
             forKey:(NSString *)key;
- (void)willChangeValueForKey:(NSString *)key
              withSetMutation:(NSKeyValueSetMutationKind)kind
                 usingObjects:(NSSet *)objects;
- (void)didChangeValueForKey:(NSString *)key
             withSetMutation:(NSKeyValueSetMutationKind)kind
                usingObjects:(NSSet *)objects;
@end
