/* SPDX-License-Identifier: MIT */
#pragma once
#import <StoreKit/SKProduct.h>
@interface SKPayment : NSObject <NSCopying,NSMutableCopying>
+ (instancetype)paymentWithProduct:(SKProduct *)product;
+ (instancetype)paymentWithProductIdentifier:(NSString *)identifier;
@property(nonatomic,readonly,copy) NSString *productIdentifier,*applicationUsername;
@property(nonatomic,readonly,copy) NSData *requestData;
@property(nonatomic,readonly) NSInteger quantity;
@property(nonatomic,readonly) BOOL simulatesAskToBuyInSandbox;
@end
@interface SKMutablePayment : SKPayment
@property(nonatomic,readwrite,copy) NSString *productIdentifier,*applicationUsername;
@property(nonatomic,readwrite,copy) NSData *requestData;
@property(nonatomic,readwrite) NSInteger quantity;
@property(nonatomic,readwrite) BOOL simulatesAskToBuyInSandbox;
@end
