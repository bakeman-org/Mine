/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
typedef NSString *NSErrorDomain;
FOUNDATION_EXPORT NSErrorDomain const NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain,
    NSURLErrorDomain, NSMachErrorDomain;
FOUNDATION_EXPORT NSString *const NSHelpAnchorErrorKey, *const NSRecoveryAttempterErrorKey, *const NSStringEncodingErrorKey;
FOUNDATION_EXPORT NSString *const NSDebugDescriptionErrorKey;
FOUNDATION_EXPORT NSString *const NSLocalizedDescriptionKey,
    *const NSLocalizedFailureErrorKey,
    *const NSLocalizedFailureReasonErrorKey,
        *const NSLocalizedRecoverySuggestionErrorKey,
            *const NSLocalizedRecoveryOptionsErrorKey,
                *const NSFilePathErrorKey, *const NSUnderlyingErrorKey, *const NSMultipleUnderlyingErrorsKey, *const NSURLErrorKey;
@interface NSError : NSObject <NSCopying>
+ (instancetype)errorWithDomain:(NSErrorDomain)domain
                           code:(NSInteger)code
                       userInfo:(NSDictionary *)info;
- (instancetype)initWithDomain:(NSErrorDomain)domain
                          code:(NSInteger)code
                      userInfo:(NSDictionary *)info;
@property(readonly, copy) NSErrorDomain _Nonnull domain;
@property(readonly) NSInteger code;
@property(readonly, copy) NSDictionary * _Nonnull userInfo;
@property(readonly, copy) NSString * _Nonnull localizedDescription;
@property(readonly, copy) NSString * _Nullable localizedFailureReason, * _Nullable localizedRecoverySuggestion;
@property(readonly, copy) NSArray * _Nullable localizedRecoveryOptions;
@property(readonly, retain) id _Nullable recoveryAttempter;
@property(readonly, copy) NSString * _Nullable helpAnchor;
@end
