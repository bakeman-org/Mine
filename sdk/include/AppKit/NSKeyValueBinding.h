/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
typedef NSString *NSBindingName, *NSBindingInfoKey, *NSBindingOption;
FOUNDATION_EXPORT NSBindingName const NSValueBinding, NSEnabledBinding, NSHiddenBinding,
    NSTitleBinding, NSContentBinding, NSSelectionIndexesBinding;
FOUNDATION_EXPORT NSBindingName const NSContentArrayBinding, NSContentObjectsBinding, NSContentValuesBinding,
    NSFilterPredicateBinding, NSInitialValueBinding, NSMaxValueBinding, NSMinValueBinding, NSPredicateBinding,
    NSSelectedObjectBinding, NSSelectedIndexBinding, NSSelectedTagBinding;
FOUNDATION_EXPORT NSBindingInfoKey const NSObservedObjectKey, NSObservedKeyPathKey, NSOptionsKey;
FOUNDATION_EXPORT NSBindingOption const NSValueTransformerNameBindingOption,
    NSValueTransformerBindingOption, NSNullPlaceholderBindingOption,
    NSContinuouslyUpdatesValueBindingOption;
FOUNDATION_EXPORT NSBindingOption const NSAllowsEditingMultipleValuesSelectionBindingOption,
    NSConditionallySetsEditableBindingOption, NSConditionallySetsEnabledBindingOption,
    NSMultipleValuesPlaceholderBindingOption, NSNoSelectionPlaceholderBindingOption, NSNotApplicablePlaceholderBindingOption,
    NSPredicateFormatBindingOption, NSRaisesForNotApplicableKeysBindingOption, NSSelectsAllWhenSettingContentBindingOption,
    NSValidatesImmediatelyBindingOption;
FOUNDATION_EXPORT id const NSMultipleValuesMarker, NSNoSelectionMarker, NSNotApplicableMarker;
FOUNDATION_EXPORT BOOL NSIsControllerMarker(id);
@interface NSObject (NSKeyValueBindingCreation)
+ (void)exposeBinding:(NSBindingName)binding;
@property(readonly, copy) NSArray<NSString *> *exposedBindings;
- (void)bind:(NSBindingName)binding
       toObject:(id)object
    withKeyPath:(NSString *)path
        options:(NSDictionary *)options;
- (void)unbind:(NSBindingName)binding;
- (NSDictionary *)infoForBinding:(NSBindingName)binding;
@end
