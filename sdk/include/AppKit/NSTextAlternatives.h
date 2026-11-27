/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const NSTextAlternativesAttributeName;
FOUNDATION_EXPORT NSString *const NSTextAlternativesSelectedAlternativeStringNotification;

@interface NSTextAlternatives : NSObject <NSSecureCoding>
- (instancetype)initWithPrimaryString:(NSString *)primary alternativeStrings:(NSArray<NSString *> *)alternatives;
@property(readonly, copy) NSString *primaryString;
@property(readonly, copy) NSArray<NSString *> *alternativeStrings;
- (void)noteSelectedAlternativeString:(NSString *)alternative;
@end
