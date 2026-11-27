/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class SKRequest;

@protocol SKRequestDelegate <NSObject>
@optional
- (void)requestDidFinish:(SKRequest * _Nonnull)request;
- (void)request:(SKRequest * _Nonnull)request didFailWithError:(NSError * _Nonnull)error;
@end

@interface SKRequest : NSObject
@property (nonatomic, weak, nullable) id<SKRequestDelegate> delegate;
- (void)start;
- (void)cancel;
@end

FOUNDATION_EXPORT NSString * _Nonnull const SKErrorDomain;
typedef NSInteger SKErrorCode;
enum { SKErrorUnknown=0, SKErrorClientInvalid=1, SKErrorPaymentCancelled=2, SKErrorPaymentInvalid=3, SKErrorPaymentNotAllowed=4, SKErrorStoreProductNotAvailable=5 };
