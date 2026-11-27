/* SPDX-License-Identifier: MIT */
#pragma once
#import <StoreKit/SKRequest.h>

@interface SKReceiptRefreshRequest : SKRequest
- (nonnull instancetype)initWithReceiptProperties:(nullable NSDictionary<NSString *, id> *)properties;
@property (nonatomic, readonly, copy, nullable) NSDictionary<NSString *, id> *receiptProperties;
@end
